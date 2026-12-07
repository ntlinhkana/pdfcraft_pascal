#include "pcmp_reader_internal.h"

#include <math.h>
#include <string.h>

enum {
    MAX_BOOKMARKS = 20000,
    MAX_ENTRY_DEPTH = 64,
    MAX_PAGE_FIELDS = 10000,
    MAX_FIELD_OPTIONS = 10000,
    MAX_ATTACHMENTS = 10000,
    MAX_SIGNATURES = 1000,
    MAX_SIGNATURE_SIZE = 1024 * 1024
};

static void clear_outline(pcm_doc *doc)
{
    fz_free(doc->ctx, doc->bookmarks);
    fz_drop_outline(doc->ctx, doc->outline);
    doc->bookmarks = NULL;
    doc->outline = NULL;
    doc->bookmark_count = 0;
}

void pcm_drop_navigation(pcm_doc *doc)
{
    clear_outline(doc);
    pdf_drop_obj(doc->ctx, doc->attachments);
    fz_free(doc->ctx, doc->signatures);
}

static void clear_fields(pcm_page *page)
{
    for (size_t i = 0; i < page->field_count; ++i) {
        fz_free(page->doc->ctx, (char *)page->fields[i].name);
        fz_free(page->doc->ctx, (pcm_field_option *)page->fields[i].options);
    }
    fz_free(page->doc->ctx, page->fields);
    fz_free(page->doc->ctx, page->field_annotation_flags);
    page->fields = NULL;
    page->field_annotation_flags = NULL;
    page->field_count = 0;
}

void pcm_drop_page_navigation(pcm_page *page)
{
    clear_fields(page);
    fz_drop_link(page->doc->ctx, page->links);
}

static pcm_destination read_destination(pcm_doc *doc, const char *uri)
{
    pcm_destination result = { .page = -1 };
    fz_link_dest value;

    if (!uri || fz_is_external_link(doc->ctx, uri))
        return result;
    value = pdf_resolve_link_dest(doc->ctx, doc->pdf, uri);
    if (value.loc.page < 0 || value.loc.page >= doc->count)
        return result;
    result.page = value.loc.page;
    switch (value.type) {
    case FZ_LINK_DEST_FIT: case FZ_LINK_DEST_FIT_B: result.kind = PCM_VIEW_FIT; break;
    case FZ_LINK_DEST_FIT_H: case FZ_LINK_DEST_FIT_BH: result.kind = PCM_VIEW_WIDTH; break;
    case FZ_LINK_DEST_FIT_V: case FZ_LINK_DEST_FIT_BV: result.kind = PCM_VIEW_HEIGHT; break;
    case FZ_LINK_DEST_FIT_R:
        if (isfinite(value.w) && value.w > 0 && isfinite(value.h) && value.h > 0) {
            result.kind = PCM_VIEW_RECT;
            result.width = value.w;
            result.height = value.h;
        }
        break;
    case FZ_LINK_DEST_XYZ:
        if (isfinite(value.zoom) && value.zoom > 0)
            result.zoom = value.zoom / 100;
        break;
    }
    if (isfinite(value.x)) {
        result.coordinates |= 1;
        result.x = value.x;
    }
    if (isfinite(value.y)) {
        result.coordinates |= 2;
        result.y = value.y;
    }
    return result;
}

static void read_outline(pcm_doc *doc, fz_outline *node, int parent, int depth, size_t *capacity)
{
    fz_context *ctx = doc->ctx;

    if (depth == MAX_ENTRY_DEPTH && node)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The bookmark tree exceeds the nesting limit");
    for (; node; node = node->next) {
        size_t index = doc->bookmark_count;
        if (index == MAX_BOOKMARKS)
            fz_throw(ctx, FZ_ERROR_LIMIT, "The bookmark tree exceeds the item limit");
        if (index == *capacity) {
            size_t next = *capacity ? *capacity * 2 : 16;
            if (next > MAX_BOOKMARKS)
                next = MAX_BOOKMARKS;
            doc->bookmarks = fz_realloc_array(ctx, doc->bookmarks, next, pcm_bookmark);
            *capacity = next;
        }
        doc->bookmarks[index] = (pcm_bookmark){node->title, parent, read_destination(doc, node->uri)};
        if (doc->bookmarks[index].destination.page < 0 && node->page.page >= 0 && node->page.page < doc->count)
            doc->bookmarks[index].destination.page = node->page.page;
        ++doc->bookmark_count;
        read_outline(doc, node->down, (int)index, depth + 1, capacity);
    }
}

int PCM_CALL pcm_doc_bookmarks(pcm_doc *doc, const pcm_bookmark **items,
    size_t *count, pcm_error *error)
{
    fz_context *ctx;
    size_t capacity = 0;

    reset_error(error);
    if (items)
        *items = NULL;
    if (count)
        *count = 0;
    if (!doc || !items || !count)
        return fail(error, PCM_INVALID, "A PDF document and outline outputs are required");
    if (!doc->has_outline) {
        ctx = doc->ctx;
        fz_try(ctx) {
            doc->outline = pdf_load_outline(ctx, doc->pdf);
            read_outline(doc, doc->outline, -1, 0, &capacity);
        }
        fz_catch(ctx) {
            clear_outline(doc);
            return fail(error, PCM_ERROR, fz_caught_message(ctx));
        }
        doc->has_outline = 1;
    }
    *items = doc->bookmarks;
    *count = doc->bookmark_count;
    return PCM_OK;
}

int PCM_CALL pcm_doc_named_page(pcm_doc *doc, const char *name,
    int32_t *target, pcm_error *error)
{
    fz_context *ctx;
    pdf_obj *needle = NULL;

    reset_error(error);
    if (target)
        *target = -1;
    if (!doc || !name || !target)
        return fail(error, PCM_INVALID, "A PDF document, destination name, and page output are required");
    ctx = doc->ctx;
    fz_var(needle);
    fz_try(ctx) {
        pdf_obj *dest, *page;
        int index;
        needle = pdf_new_text_string(ctx, name);
        dest = pdf_lookup_dest(ctx, doc->pdf, needle);
        if (pdf_is_dict(ctx, dest))
            dest = pdf_dict_get(ctx, dest, PDF_NAME(D));
        if (pdf_is_array(ctx, dest)) {
            page = pdf_array_get(ctx, dest, 0);
            index = pdf_is_int(ctx, page) ? pdf_to_int(ctx, page) :
                pdf_lookup_page_number(ctx, doc->pdf, page);
            if (index >= 0 && index < doc->count)
                *target = index;
        }
    }
    fz_always(ctx) {
        pdf_drop_obj(ctx, needle);
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return PCM_OK;
}

static int contains(fz_rect rect, fz_point point)
{
    return point.x >= rect.x0 && point.x <= rect.x1 && point.y >= rect.y0 && point.y <= rect.y1;
}

int PCM_CALL pcm_page_link(pcm_page *page, double x, double y,
    pcm_destination *destination, const char **uri, pcm_error *error)
{
    fz_context *ctx;
    fz_point point;

    reset_error(error);
    if (destination)
        *destination = (pcm_destination){ .page = -1 };
    if (uri)
        *uri = NULL;
    if (!page || !destination || !uri || !isfinite(x) || !isfinite(y))
        return fail(error, PCM_INVALID, "A PDF page, finite point, and link outputs are required");
    ctx = page->doc->ctx;
    point = fz_transform_point(fz_make_point((float)x, (float)y), page->pdf_to_display);
    fz_try(ctx) {
        fz_link *item, *hit = NULL;
        if (!page->has_links) {
            page->links = pdf_load_links(ctx, page->pdf);
            page->has_links = 1;
        }
        for (item = page->links; item; item = item->next)
            if (item->uri && contains(item->rect, point))
                hit = item;
        if (hit) {
            if (fz_is_external_link(ctx, hit->uri))
                *uri = hit->uri;
            else
                *destination = read_destination(page->doc, hit->uri);
        }
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return PCM_OK;
}

static int field_kind(enum pdf_widget_type type)
{
    switch (type) {
    case PDF_WIDGET_TYPE_BUTTON: return 1;
    case PDF_WIDGET_TYPE_CHECKBOX: return 2;
    case PDF_WIDGET_TYPE_RADIOBUTTON: return 3;
    case PDF_WIDGET_TYPE_COMBOBOX: return 4;
    case PDF_WIDGET_TYPE_LISTBOX: return 5;
    case PDF_WIDGET_TYPE_TEXT: return 6;
    case PDF_WIDGET_TYPE_SIGNATURE: return 7;
    default: return 0;
    }
}

static const char *field_value_text(fz_context *ctx, pdf_obj *value)
{
    if (pdf_is_name(ctx, value))
        return pdf_to_name(ctx, value);
    return pdf_to_text_string(ctx, value);
}

static int field_option_selected(fz_context *ctx, pdf_obj *values, const char *value)
{
    if (pdf_is_array(ctx, values)) {
        int count = pdf_array_len(ctx, values);
        if (count > MAX_FIELD_OPTIONS)
            fz_throw(ctx, FZ_ERROR_LIMIT, "Too many selected form field options");
        for (int i = 0; i < count; ++i)
            if (strcmp(field_value_text(ctx, pdf_array_get(ctx, values, i)), value) == 0)
                return 1;
        return 0;
    }
    return pdf_is_string(ctx, values) && strcmp(field_value_text(ctx, values), value) == 0;
}

static void read_field(fz_context *ctx, pdf_annot *widget, pcm_field *field)
{
    pdf_obj *object = pdf_annot_obj(ctx, widget);
    pdf_obj *value = pdf_dict_get_inheritable(ctx, object, PDF_NAME(V));

    field->kind = field_kind(pdf_widget_type(ctx, widget));
    field->flags = pdf_field_flags(ctx, object);
    field->name = pdf_load_field_name(ctx, object);
    field->tooltip = pdf_field_label(ctx, object);
    field->value = field_value_text(ctx, value);
    field->bounds = rect_to_abi(pdf_to_rect(ctx, pdf_dict_get(ctx, object, PDF_NAME(Rect))));
    if (field->kind == 2 || field->kind == 3)
        field->export_value = pdf_to_name(ctx, pdf_button_field_on_state(ctx, object));
    if (field->kind == 4 || field->kind == 5) {
        int count = pdf_choice_field_option_count(ctx, object);
        pcm_field_option *options;
        if (count == 0)
            return;
        if (count > MAX_FIELD_OPTIONS)
            fz_throw(ctx, FZ_ERROR_LIMIT, "The form field exceeds the option limit");
        options = fz_malloc_array(ctx, count, pcm_field_option);
        field->options = options;
        field->option_count = count;
        for (int i = 0; i < count; ++i) {
            const char *export = pdf_choice_field_option(ctx, object, 1, i);
            options[i].title = pdf_choice_field_option(ctx, object, 0, i);
            options[i].selected = field_option_selected(ctx, value, export);
        }
    }
}

int PCM_CALL pcm_page_fields(pcm_page *page, const pcm_field **items,
    size_t *count, pcm_error *error)
{
    fz_context *ctx;

    reset_error(error);
    if (items)
        *items = NULL;
    if (count)
        *count = 0;
    if (!page || !items || !count)
        return fail(error, PCM_INVALID, "A PDF page and form field outputs are required");
    if (!page->has_fields) {
        ctx = page->doc->ctx;
        fz_try(ctx) {
            pdf_annot *widget;
            size_t capacity = 0;
            for (widget = pdf_first_widget(ctx, page->pdf); widget; widget = pdf_next_widget(ctx, widget)) {
                pcm_field *item;
                if (page->field_count == MAX_PAGE_FIELDS)
                    fz_throw(ctx, FZ_ERROR_LIMIT, "The page exceeds the form field limit");
                if (page->field_count == capacity) {
                    capacity = capacity ? capacity * 2 : 16;
                    if (capacity > MAX_PAGE_FIELDS)
                        capacity = MAX_PAGE_FIELDS;
                    page->fields = fz_realloc_array(ctx, page->fields, capacity, pcm_field);
                    page->field_annotation_flags = fz_realloc_array(ctx, page->field_annotation_flags, capacity, int32_t);
                }
                page->field_annotation_flags[page->field_count] = pdf_annot_flags(ctx, widget);
                item = &page->fields[page->field_count++];
                memset(item, 0, sizeof(*item));
                read_field(ctx, widget, item);
            }
        }
        fz_catch(ctx) {
            clear_fields(page);
            return fail(error, PCM_ERROR, fz_caught_message(ctx));
        }
        page->has_fields = 1;
    }
    *items = page->fields;
    *count = page->field_count;
    return PCM_OK;
}

int PCM_CALL pcm_page_fields_with_flags(pcm_page *page, const pcm_field **items,
    const int32_t **annotation_flags, size_t *count, pcm_error *error)
{
    if (!annotation_flags) {
        if (items) *items = NULL;
        if (count) *count = 0;
        return fail(error, PCM_INVALID, "A widget annotation flag output is required");
    }
    *annotation_flags = NULL;
    int status = pcm_page_fields(page, items, count, error);
    if (status == PCM_OK)
        *annotation_flags = page->field_annotation_flags;
    return status;
}

int PCM_CALL pcm_page_fill_candidate(pcm_page *page, double x, double y,
    int32_t *found, pcm_error *error)
{
    fz_context *ctx;

    reset_error(error);
    if (found)
        *found = 0;
    if (!page || !found || !isfinite(x) || !isfinite(y))
        return fail(error, PCM_INVALID, "A PDF page, finite point, and fill candidate output are required");
    ctx = page->doc->ctx;
    fz_try(ctx) {
        pdf_annot *annot;
        for (annot = pdf_first_annot(ctx, page->pdf); annot; annot = pdf_next_annot(ctx, annot)) {
            enum pdf_annot_type type = pdf_annot_type(ctx, annot);
            if (type == PDF_ANNOT_FREE_TEXT || type == PDF_ANNOT_STAMP || type == PDF_ANNOT_INK) {
                pdf_obj *object = pdf_annot_obj(ctx, annot);
                fz_rect area = pdf_to_rect(ctx, pdf_dict_get(ctx, object, PDF_NAME(Rect)));
                if (contains(area, fz_make_point((float)x, (float)y))) {
                    *found = 1;
                    break;
                }
            }
        }
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return PCM_OK;
}

static int load_attachments(pcm_doc *doc)
{
    fz_context *ctx = doc->ctx;
    int count;

    if (!doc->has_attachments) {
        doc->attachments = pdf_load_name_tree(ctx, doc->pdf, PDF_NAME(EmbeddedFiles));
        doc->has_attachments = 1;
    }
    count = pdf_dict_len(ctx, doc->attachments);
    if (count > MAX_ATTACHMENTS)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The document exceeds the attachment limit");
    return count;
}

int PCM_CALL pcm_doc_attachment_count(pcm_doc *doc, size_t *count, pcm_error *error)
{
    fz_context *ctx;

    reset_error(error);
    if (count)
        *count = 0;
    if (!doc || !count)
        return fail(error, PCM_INVALID, "A PDF document and attachment count output are required");
    ctx = doc->ctx;
    fz_try(ctx) {
        *count = (size_t)load_attachments(doc);
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return PCM_OK;
}

int PCM_CALL pcm_doc_attachment_name(pcm_doc *doc, int32_t index,
    const char **name, pcm_error *error)
{
    fz_context *ctx;

    reset_error(error);
    if (name)
        *name = NULL;
    if (!doc || !name || index < 0)
        return fail(error, PCM_INVALID, "A PDF document and attachment name output are required");
    ctx = doc->ctx;
    fz_try(ctx) {
        pdf_obj *entry;
        if (index >= load_attachments(doc))
            fz_throw(ctx, FZ_ERROR_ARGUMENT, "Attachment number is out of range");
        entry = pdf_dict_get_val(ctx, doc->attachments, index);
        *name = pdf_dict_get_text_string(ctx, entry, PDF_NAME(UF));
        if (!**name)
            *name = pdf_dict_get_text_string(ctx, entry, PDF_NAME(F));
        if (!**name)
            *name = pdf_to_name(ctx, pdf_dict_get_key(ctx, doc->attachments, index));
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return PCM_OK;
}

int PCM_CALL pcm_doc_attachment(pcm_doc *doc, int32_t index, pcm_buffer *out, pcm_error *error)
{
    fz_context *ctx;
    fz_buffer *data = NULL;
    fz_stream *stream = NULL;
    size_t length = 0;
    unsigned char *bytes;

    reset_error(error);
    if (out)
        memset(out, 0, sizeof(*out));
    if (!doc || !out || index < 0)
        return fail(error, PCM_INVALID, "A PDF document and attachment data output are required");
    ctx = doc->ctx;
    fz_var(data);
    fz_var(stream);
    fz_var(length);
    fz_try(ctx) {
        pdf_obj *entry, *streams, *file;
        size_t part;
        unsigned char block[16384];
        if (index >= load_attachments(doc))
            fz_throw(ctx, FZ_ERROR_ARGUMENT, "Attachment number is out of range");
        entry = pdf_dict_get_val(ctx, doc->attachments, index);
        streams = pdf_dict_get(ctx, entry, PDF_NAME(EF));
        file = pdf_dict_get(ctx, streams, PDF_NAME(UF));
        if (!pdf_is_stream(ctx, file))
            file = pdf_dict_get(ctx, streams, PDF_NAME(F));
        if (!pdf_is_stream(ctx, file))
            fz_throw(ctx, FZ_ERROR_FORMAT, "The attachment is missing its embedded file stream");
        stream = pdf_open_stream(ctx, file);
        data = fz_new_buffer(ctx, 4096);
        while ((part = fz_read(ctx, stream, block, sizeof(block))) != 0) {
            length += part;
            if (length > PCM_MAX_BYTES)
                fz_throw(ctx, FZ_ERROR_LIMIT, "Attachment exceeds the file size limit");
            fz_append_data(ctx, data, block, part);
        }
        out->length = fz_buffer_storage(ctx, data, &bytes);
        out->data = bytes;
        out->owner = data;
        data = NULL;
    }
    fz_always(ctx) {
        fz_drop_stream(ctx, stream);
        fz_drop_buffer(ctx, data);
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return PCM_OK;
}

void PCM_CALL pcm_doc_buffer_drop(pcm_doc *doc, pcm_buffer *buffer)
{
    if (doc && buffer) {
        fz_drop_buffer(doc->ctx, buffer->owner);
        memset(buffer, 0, sizeof(*buffer));
    }
}

typedef struct sig_reader {
    pcm_doc *doc;
    pdf_obj *certification;
    pdf_obj *seen[MAX_SIGNATURES];
    size_t capacity, forms;
} sig_reader;

static int certification_permission(fz_context *ctx, pdf_obj *signature)
{
    pdf_obj *refs = pdf_dict_get(ctx, signature, PDF_NAME(Reference));
    int count = pdf_array_len(ctx, refs);
    if (count > MAX_SIGNATURES)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The signature exceeds the reference limit");
    for (int i = 0; i < count; ++i) {
        pdf_obj *item = pdf_array_get(ctx, refs, i);
        if (pdf_name_eq(ctx, pdf_dict_get(ctx, item, PDF_NAME(TransformMethod)), PDF_NAME(DocMDP))) {
            pdf_obj *parameters = pdf_dict_get(ctx, item, PDF_NAME(TransformParams));
            int value = pdf_dict_get_int(ctx, parameters, PDF_NAME(P));
            return value >= 1 && value <= 3 ? value : 2;
        }
    }
    return 0;
}

static void read_signature(sig_reader *state, pdf_obj *signature)
{
    pcm_doc *doc = state->doc;
    fz_context *ctx = doc->ctx;
    pdf_obj *raw, *range;
    pcm_signature *item;
    size_t length;
    int count;

    if (!pdf_is_dict(ctx, signature))
        return;
    signature = pdf_resolve_indirect(ctx, signature);
    for (size_t i = 0; i < doc->signature_count; ++i)
        if (state->seen[i] == signature)
            return;
    if (doc->signature_count == MAX_SIGNATURES)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The document exceeds the signature limit");
    if (doc->signature_count == state->capacity) {
        size_t capacity = state->capacity ? state->capacity * 2 : 8;
        if (capacity > MAX_SIGNATURES)
            capacity = MAX_SIGNATURES;
        doc->signatures = fz_realloc_array(ctx, doc->signatures, capacity, pcm_signature);
        state->capacity = capacity;
    }
    state->seen[doc->signature_count] = signature;
    item = &doc->signatures[doc->signature_count++];
    memset(item, 0, sizeof(*item));
    item->subfilter = pdf_to_name(ctx, pdf_dict_get(ctx, signature, PDF_NAME(SubFilter)));
    item->reason = pdf_dict_get_text_string(ctx, signature, PDF_NAME(Reason));
    item->time = pdf_dict_get_text_string(ctx, signature, PDF_NAME(M));
    item->certification = certification_permission(ctx, signature);
    if (!item->certification && signature == state->certification)
        item->certification = 2;
    raw = pdf_dict_get(ctx, signature, PDF_NAME(Contents));
    length = pdf_to_str_len(ctx, raw);
    if (length && length <= MAX_SIGNATURE_SIZE) {
        item->contents = (const uint8_t *)pdf_to_str_buf(ctx, raw);
        item->content_length = length;
    }
    range = pdf_dict_get(ctx, signature, PDF_NAME(ByteRange));
    count = pdf_array_len(ctx, range);
    if (count <= 16) {
        for (int i = 0; i < count; ++i) {
            int64_t value = pdf_to_int64(ctx, pdf_array_get(ctx, range, i));
            if (value < 0 || value > INT32_MAX)
                return;
            item->byte_range[i] = (int32_t)value;
        }
        item->range_count = count;
    }
}

static void scan_signature_fields(sig_reader *state, pdf_obj *fields, pdf_obj *type, int depth)
{
    fz_context *ctx = state->doc->ctx;
    int count = pdf_array_len(ctx, fields);

    if (count && depth == MAX_ENTRY_DEPTH)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The signature field tree exceeds the nesting limit");
    for (int i = 0; i < count; ++i) {
        pdf_obj *node = pdf_array_get(ctx, fields, i);
        pdf_obj *field_type = pdf_dict_get(ctx, node, PDF_NAME(FT));
        if (++state->forms > PCM_MAX_PAGES)
            fz_throw(ctx, FZ_ERROR_LIMIT, "The document exceeds the form field limit");
        if (!field_type)
            field_type = type;
        if (pdf_name_eq(ctx, field_type, PDF_NAME(Sig)))
            read_signature(state, pdf_dict_get(ctx, node, PDF_NAME(V)));
        scan_signature_fields(state, pdf_dict_get(ctx, node, PDF_NAME(Kids)), field_type, depth + 1);
    }
}

int PCM_CALL pcm_doc_signatures(pcm_doc *doc, const pcm_signature **items,
    size_t *count, pcm_error *error)
{
    fz_context *ctx;

    reset_error(error);
    if (items)
        *items = NULL;
    if (count)
        *count = 0;
    if (!doc || !items || !count)
        return fail(error, PCM_INVALID, "A PDF document and signature outputs are required");
    if (!doc->has_signatures) {
        ctx = doc->ctx;
        fz_try(ctx) {
            pdf_obj *root = pdf_dict_get(ctx, pdf_trailer(ctx, doc->pdf), PDF_NAME(Root));
            pdf_obj *form = pdf_dict_get(ctx, root, PDF_NAME(AcroForm));
            pdf_obj *perms = pdf_dict_get(ctx, root, PDF_NAME(Perms));
            sig_reader state = {.doc = doc};
            state.certification = pdf_resolve_indirect(ctx, pdf_dict_get(ctx, perms, PDF_NAME(DocMDP)));
            scan_signature_fields(&state, pdf_dict_get(ctx, form, PDF_NAME(Fields)), NULL, 0);
            read_signature(&state, state.certification);
        }
        fz_catch(ctx) {
            fz_free(ctx, doc->signatures);
            doc->signatures = NULL;
            doc->signature_count = 0;
            return fail(error, PCM_ERROR, fz_caught_message(ctx));
        }
        doc->has_signatures = 1;
    }
    *items = doc->signatures;
    *count = doc->signature_count;
    return PCM_OK;
}
