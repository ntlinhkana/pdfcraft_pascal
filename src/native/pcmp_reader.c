#define WIN32_LEAN_AND_MEAN
#include <windows.h>

#include "pcmp_reader_internal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static void quiet(void *user, const char *message)
{
    (void)user;
    (void)message;
}

static pcm_matrix matrix_to_abi(fz_matrix m)
{
    return (pcm_matrix){m.a, m.b, m.c, m.d, m.e, m.f};
}

uint32_t PCM_CALL pcm_abi_version(void)
{
    return PCM_ABI_VERSION;
}

const char *PCM_CALL pcm_mupdf_version(void)
{
    return FZ_VERSION;
}

static int form_type(fz_context *ctx, pdf_document *pdf)
{
    pdf_obj *root = pdf_dict_get(ctx, pdf_trailer(ctx, pdf), PDF_NAME(Root));
    pdf_obj *form = pdf_dict_get(ctx, root, PDF_NAME(AcroForm));
    pdf_obj *xfa = pdf_dict_get(ctx, form, PDF_NAME(XFA));
    if (pdf_is_array(ctx, xfa) || pdf_is_stream(ctx, xfa))
        return pdf_to_bool(ctx, pdf_dict_gets(ctx, root, "NeedsRendering")) ? 2 : 3;
    return pdf_is_dict(ctx, form) ? 1 : 0;
}

int PCM_CALL pcm_doc_open(const void *bytes, size_t length, const char *password,
    pcm_doc **out, pcm_doc_info *info, pcm_error *error)
{
    pcm_doc *doc;
    fz_context *ctx;
    fz_stream *stream = NULL;
    int status = PCM_OK;
    int role;
    pcm_doc_info result = {0};

    reset_error(error);
    if (out)
        *out = NULL;
    if (info)
        memset(info, 0, sizeof(*info));
    if (!out || !info || !bytes || !length || length > PCM_MAX_BYTES)
        return fail(error, PCM_INVALID, "The PDF is empty, too large, or missing an output handle");
    doc = calloc(1, sizeof(*doc));
    if (!doc)
        return fail(error, PCM_ERROR, "Could not allocate a PDF document");
    ctx = fz_new_context(NULL, NULL, PCM_STORE_BYTES);
    if (!ctx) {
        free(doc);
        return fail(error, PCM_ERROR, "Could not initialize the MuPDF context");
    }
    fz_set_error_callback(ctx, quiet, NULL);
    fz_set_warning_callback(ctx, quiet, NULL);
    doc->ctx = ctx;
    doc->refs = 1;

    fz_var(stream);
    fz_var(status);
    fz_try(ctx) {
        stream = fz_open_memory(ctx, bytes, length);
        doc->pdf = pdf_open_document_with_stream(ctx, stream);
        role = pdf_authenticate_password(ctx, doc->pdf, password ? password : "");
        if (!role)
            status = fail(error, PCM_PASSWORD, "The PDF requires a correct user or owner password");
        else {
            doc->count = pdf_count_pages(ctx, doc->pdf);
            if (doc->count < 1 || doc->count > PCM_MAX_PAGES)
                status = fail(error, PCM_RANGE, "The PDF page count is out of range");
            result.page_count = doc->count;
            result.revision = doc->pdf->crypt ? pdf_crypt_revision(ctx, doc->pdf->crypt) : -1;
            result.owner = (role & 4) != 0;
            result.repaired = pdf_was_repaired(ctx, doc->pdf);
            result.form_type = form_type(ctx, doc->pdf);
            result.permissions = doc->pdf->crypt ?
                (uint32_t)pdf_crypt_permissions(ctx, doc->pdf->crypt) : 0xfffffffcu;
        }
    }
    fz_always(ctx) {
        fz_drop_stream(ctx, stream);
    }
    fz_catch(ctx) {
        status = fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    if (status != PCM_OK) {
        pcm_doc_drop(doc);
        return status;
    }
    *info = result;
    *out = doc;
    return PCM_OK;
}

void PCM_CALL pcm_doc_drop(pcm_doc *doc)
{
    if (doc && --doc->refs == 0) {
        pcm_drop_navigation(doc);
        pdf_drop_document(doc->ctx, doc->pdf);
        fz_drop_context(doc->ctx);
        free(doc);
    }
}

static void read_page_info(pcm_doc *doc, pdf_obj *obj, pcm_page_info *info)
{
    fz_context *ctx = doc->ctx;
    fz_rect crop, display;
    fz_matrix ctm, inverse;
    int rotation;

    pdf_page_obj_transform(ctx, obj, &crop, &ctm);
    display = fz_transform_rect(crop, ctm);
    if (fz_is_empty_rect(display) || !isfinite(display.x0) ||
        !isfinite(display.y0) || !isfinite(display.x1) || !isfinite(display.y1) ||
        fz_try_invert_matrix(&inverse, ctm))
        fz_throw(ctx, FZ_ERROR_FORMAT, "The page has invalid dimensions");
    rotation = pdf_dict_get_inheritable_int(ctx, obj, PDF_NAME(Rotate)) % 360;
    if (rotation < 0)
        rotation += 360;
    info->crop = rect_to_abi(crop);
    info->pdf_to_display = matrix_to_abi(ctm);
    info->width = display.x1 - display.x0;
    info->height = display.y1 - display.y0;
    info->quarter_turns = ((rotation + 45) / 90) % 4;
}

int PCM_CALL pcm_doc_page_info(pcm_doc *doc, int32_t index, pcm_page_info *info,
    pcm_error *error)
{
    fz_context *ctx;
    pcm_page_info result;

    reset_error(error);
    if (!doc || !info)
        return fail(error, PCM_INVALID, "A PDF document and page info output are required");
    if (index < 0 || index >= doc->count)
        return fail(error, PCM_RANGE, "Page number is out of range");
    ctx = doc->ctx;
    fz_try(ctx) {
        read_page_info(doc, pdf_lookup_page_obj(ctx, doc->pdf, index), &result);
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    *info = result;
    return PCM_OK;
}

int PCM_CALL pcm_page_open(pcm_doc *doc, int32_t index, pcm_page **out, pcm_page_info *info,
    pcm_error *error)
{
    fz_context *ctx;
    pcm_page *page;
    pcm_page_info result;

    reset_error(error);
    if (out)
        *out = NULL;
    if (!doc || !out || !info)
        return fail(error, PCM_INVALID, "A PDF document and page outputs are required");
    if (index < 0 || index >= doc->count)
        return fail(error, PCM_RANGE, "Page number is out of range");
    page = calloc(1, sizeof(*page));
    if (!page)
        return fail(error, PCM_ERROR, "Could not allocate a PDF page");
    page->doc = doc;
    ++doc->refs;
    ctx = doc->ctx;
    fz_try(ctx) {
        page->pdf = pdf_load_page(ctx, doc->pdf, index);
        read_page_info(doc, page->pdf->obj, &result);
        page->display = pdf_bound_page(ctx, page->pdf, FZ_CROP_BOX);
        pdf_page_transform(ctx, page->pdf, NULL, &page->pdf_to_display);
    }
    fz_catch(ctx) {
        pcm_page_drop(page);
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    *info = result;
    *out = page;
    return PCM_OK;
}

void PCM_CALL pcm_page_drop(pcm_page *page)
{
    if (page) {
        pcm_doc *doc = page->doc;
        pcm_drop_page_navigation(page);
        fz_free(doc->ctx, page->characters);
        fz_drop_display_list(doc->ctx, page->list);
        pdf_drop_page(doc->ctx, page->pdf);
        free(page);
        pcm_doc_drop(doc);
    }
}

typedef struct text_builder {
    pcm_char *characters;
    size_t count, capacity;
    uint32_t line;
    fz_matrix to_pdf;
} text_builder;

static pcm_char *append_char(fz_context *ctx, text_builder *builder)
{
    size_t capacity;
    if (builder->count == PCM_MAX_CHARS)
        fz_throw(ctx, FZ_ERROR_LIMIT, "Page text exceeds the supported character limit");
    if (builder->count == builder->capacity) {
        capacity = builder->capacity ? builder->capacity * 2 : 256;
        if (capacity > PCM_MAX_CHARS)
            capacity = PCM_MAX_CHARS;
        builder->characters = fz_realloc_array(ctx, builder->characters, capacity, pcm_char);
        builder->capacity = capacity;
    }
    return &builder->characters[builder->count++];
}

static void collect_text(fz_context *ctx, fz_stext_block *block, text_builder *builder, int depth)
{
    if (depth > 128)
        fz_throw(ctx, FZ_ERROR_LIMIT, "Page text structure is nested too deeply");
    for (; block; block = block->next) {
        if (block->type == FZ_STEXT_BLOCK_STRUCT && block->u.s.down) {
            collect_text(ctx, block->u.s.down->first_block, builder, depth + 1);
            continue;
        }
        if (block->type != FZ_STEXT_BLOCK_TEXT)
            continue;
        for (fz_stext_line *line = block->u.t.first_line; line; line = line->next) {
            if (!line->first_char)
                continue;
            if (builder->count) {
                pcm_char *separator = append_char(ctx, builder);
                *separator = (pcm_char){.codepoint = '\n', .line = builder->line,
                    .flags = PCM_CHAR_LINE_BREAK};
                ++builder->line;
            }
            for (fz_stext_char *ch = line->first_char; ch; ch = ch->next) {
                pcm_char *output = append_char(ctx, builder);
                fz_quad quad = fz_transform_quad(ch->quad, builder->to_pdf);
                fz_point origin = fz_transform_point(ch->origin, builder->to_pdf);
                uint32_t code = (uint32_t)ch->c;
                if (!code || code > 0x10ffffu || (code >= 0xd800u && code <= 0xdfffu))
                    code = 0xfffdu;
                *output = (pcm_char){
                    .codepoint = code, .line = builder->line, .size = ch->size,
                    .origin_x = origin.x, .origin_y = origin.y,
                    .bounds = rect_to_abi(fz_rect_from_quad(quad)),
                };
                if ((ch->flags & FZ_STEXT_BOLD) || (ch->font && fz_font_is_bold(ctx, ch->font)))
                    output->flags |= PCM_CHAR_BOLD;
                if (ch->font && fz_font_is_italic(ctx, ch->font))
                    output->flags |= PCM_CHAR_ITALIC;
                if (line->wmode)
                    output->flags |= PCM_CHAR_VERTICAL;
                if (ch->bidi & 1)
                    output->flags |= PCM_CHAR_RTL;
            }
        }
    }
}

static void create_text(fz_context *ctx, pcm_page *page, text_builder *builder)
{
    fz_stext_page *text = NULL;
    fz_device *device = NULL;
    fz_stext_options options = {0};

    builder->to_pdf = fz_invert_matrix(page->pdf_to_display);
    options.flags = FZ_STEXT_CLIP | FZ_STEXT_SEGMENT;
    fz_var(text);
    fz_var(device);
    fz_try(ctx) {
        text = fz_new_stext_page(ctx, page->display);
        device = fz_new_stext_device(ctx, text, &options);
        pdf_run_page_contents(ctx, page->pdf, device, fz_identity, NULL);
        fz_close_device(ctx, device);
        collect_text(ctx, text->first_block, builder, 0);
    }
    fz_always(ctx) {
        fz_drop_device(ctx, device);
        fz_drop_stext_page(ctx, text);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
}

int PCM_CALL pcm_page_text(pcm_page *page, const pcm_char **characters,
    size_t *count, pcm_error *error)
{
    fz_context *ctx;
    text_builder *builder;

    reset_error(error);
    if (characters)
        *characters = NULL;
    if (count)
        *count = 0;
    if (!page || !characters || !count)
        return fail(error, PCM_INVALID, "A PDF page and text outputs are required");
    if (!page->has_text) {
        ctx = page->doc->ctx;
        builder = calloc(1, sizeof(*builder));
        if (!builder)
            return fail(error, PCM_ERROR, "Could not allocate the page text");
        fz_try(ctx) {
            create_text(ctx, page, builder);
        }
        fz_catch(ctx) {
            fz_free(ctx, builder->characters);
            free(builder);
            return fail(error, PCM_ERROR, fz_caught_message(ctx));
        }
        page->characters = builder->characters;
        page->char_count = builder->count;
        page->has_text = 1;
        free(builder);
    }
    *characters = page->characters;
    *count = page->char_count;
    return PCM_OK;
}

static VOID CALLBACK cancel_render(PVOID parameter, BOOLEAN timed_out)
{
    fz_cookie *cookie = parameter;
    (void)timed_out;
    /* MuPDF explicitly permits setting abort from another thread. */
    InterlockedExchange((volatile LONG *)&cookie->abort, 1);
}

static fz_matrix render_transform(fz_rect display, int width, int height, int rotation)
{
    fz_matrix matrix = fz_rotate(90.0f * (float)rotation);
    fz_rect rotated = fz_transform_rect(display, matrix);
    matrix = fz_concat(matrix, fz_translate(-rotated.x0, -rotated.y0));
    return fz_concat(matrix, fz_scale((float)width / (rotated.x1 - rotated.x0),
        (float)height / (rotated.y1 - rotated.y0)));
}

static void highlight_fields(fz_context *ctx, pdf_page *page, fz_device *device)
{
    static const float blue[] = {0.38f, 0.58f, 0.91f};
    pdf_annot *widget;
    fz_path *path = NULL;

    fz_var(path);
    fz_try(ctx) {
        for (widget = pdf_first_widget(ctx, page); widget; widget = pdf_next_widget(ctx, widget)) {
            fz_rect rectangle;
            if (pdf_annot_flags(ctx, widget) &
                (PDF_ANNOT_IS_HIDDEN | PDF_ANNOT_IS_INVISIBLE | PDF_ANNOT_IS_NO_VIEW))
                continue;
            rectangle = pdf_bound_widget(ctx, widget);
            if (fz_is_empty_rect(rectangle))
                continue;
            path = fz_new_path(ctx);
            fz_rectto(ctx, path, rectangle.x0, rectangle.y0, rectangle.x1, rectangle.y1);
            fz_fill_path(ctx, device, path, 0, fz_identity, fz_device_rgb(ctx),
                blue, 0.20f, fz_default_color_params);
            fz_drop_path(ctx, path);
            path = NULL;
        }
    }
    fz_always(ctx) {
        fz_drop_path(ctx, path);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
}

static void prepare_display_list(fz_context *ctx, pcm_page *page, uint32_t flags,
    fz_cookie *cookie)
{
    fz_display_list *list = NULL;
    fz_device *device = NULL;
    const char *usage = (flags & PCM_RENDER_PRINT) ? "Print" : "View";

    if (page->list && page->list_flags == flags)
        return;
    fz_drop_display_list(ctx, page->list);
    page->list = NULL;
    fz_var(list);
    fz_var(device);
    fz_var(usage);
    fz_try(ctx) {
        list = fz_new_display_list(ctx, page->display);
        device = fz_new_list_device(ctx, list);
        if (flags & PCM_RENDER_ANNOTATIONS)
            pdf_run_page_with_usage(ctx, page->pdf, device, fz_identity, usage, cookie);
        else
            pdf_run_page_contents_with_usage(ctx, page->pdf, device, fz_identity, usage, cookie);
        if ((flags & PCM_RENDER_HIGHLIGHT_FIELDS) && (flags & PCM_RENDER_ANNOTATIONS)
            && !(flags & PCM_RENDER_PRINT) && !cookie->abort)
            highlight_fields(ctx, page->pdf, device);
        fz_close_device(ctx, device);
        if (!cookie->abort && !cookie->incomplete) {
            page->list = list;
            page->list_flags = flags;
            list = NULL;
        }
    }
    fz_always(ctx) {
        fz_drop_device(ctx, device);
        fz_drop_display_list(ctx, list);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
}

int PCM_CALL pcm_page_render(pcm_page *page, int32_t width, int32_t height,
    int32_t quarter_turns, const pcm_tile *tile, uint32_t flags, void *bgra,
    size_t length, void *cancel_event, pcm_error *error)
{
    fz_context *ctx;
    fz_pixmap *pixmap = NULL;
    fz_device *device = NULL;
    fz_cookie cookie = {0};
    fz_irect clip;
    fz_rect scissor;
    HANDLE wait = NULL;
    size_t pixels;
    int status = PCM_OK;

    reset_error(error);
    if (!page || !tile || !bgra ||
        (flags & ~(uint32_t)(PCM_RENDER_ANNOTATIONS | PCM_RENDER_PRINT | PCM_RENDER_HIGHLIGHT_FIELDS)))
        return fail(error, PCM_INVALID, "A PDF page, tile, and render output buffer are required");
    if (width < 1 || height < 1 || width > 1000000 || height > 1000000 ||
        tile->left < 0 || tile->top < 0 || tile->right > width || tile->bottom > height ||
        tile->right <= tile->left || tile->bottom <= tile->top || quarter_turns < 0 || quarter_turns > 3)
        return fail(error, PCM_RANGE, "Render dimensions or rotation are out of range");
    pixels = (size_t)(tile->right - tile->left) * (size_t)(tile->bottom - tile->top);
    if (pixels > PCM_MAX_PIXELS || length < pixels * 4)
        return fail(error, PCM_RANGE, "Render area exceeds the buffer or size limit");
    if (cancel_event) {
        if (WaitForSingleObject(cancel_event, 0) == WAIT_OBJECT_0)
            return fail(error, PCM_CANCELLED, "Page rendering was cancelled");
        if (!RegisterWaitForSingleObject(&wait, cancel_event, cancel_render, &cookie,
            INFINITE, WT_EXECUTEONLYONCE))
            return fail(error, PCM_ERROR, "Could not register the render cancellation signal");
    }
    ctx = page->doc->ctx;
    clip = (fz_irect){tile->left, tile->top, tile->right, tile->bottom};
    scissor = fz_rect_from_irect(clip);
    fz_var(pixmap);
    fz_var(device);
    fz_var(status);
    fz_try(ctx) {
        prepare_display_list(ctx, page, flags, &cookie);
        if (page->list && !cookie.abort) {
            pixmap = fz_new_pixmap_with_bbox_and_data(ctx, fz_device_bgr(ctx), clip,
                NULL, 1, bgra);
            fz_clear_pixmap_with_value(ctx, pixmap, 255);
            device = fz_new_draw_device(ctx, fz_identity, pixmap);
            fz_run_display_list(ctx, page->list, device,
                render_transform(page->display, width, height, quarter_turns), scissor, &cookie);
            fz_close_device(ctx, device);
        }
    }
    fz_always(ctx) {
        fz_drop_device(ctx, device);
        fz_drop_pixmap(ctx, pixmap);
    }
    fz_catch(ctx) {
        status = fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    if (wait)
        UnregisterWaitEx(wait, INVALID_HANDLE_VALUE);
    if (cookie.abort || (cancel_event && WaitForSingleObject(cancel_event, 0) == WAIT_OBJECT_0))
        return fail(error, PCM_CANCELLED, "Page rendering was cancelled");
    if (status == PCM_OK && (cookie.incomplete || !page->list))
        return fail(error, PCM_ERROR, "MuPDF could not finish rendering the page");
    return status;
}

static int copy_utf8(const char *source, char *text, size_t capacity, size_t *needed,
    pcm_error *error)
{
    *needed = strlen(source) + 1;
    if (*needed > capacity)
        return fail(error, PCM_RANGE, "The UTF-8 buffer is too small");
    memcpy(text, source, *needed);
    return PCM_OK;
}

int PCM_CALL pcm_doc_label(pcm_doc *doc, int32_t index, char *text, size_t capacity,
    size_t *needed, pcm_error *error)
{
    fz_context *ctx;
    char label[4096];

    reset_error(error);
    if (needed)
        *needed = 0;
    if (!doc || !needed || (!text && capacity))
        return fail(error, PCM_INVALID, "A PDF document and page label output are required");
    if (index < 0 || index >= doc->count)
        return fail(error, PCM_RANGE, "Page number is out of range");
    ctx = doc->ctx;
    fz_try(ctx) {
        pdf_page_label(ctx, doc->pdf, index, label, sizeof(label));
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return copy_utf8(label, text, capacity, needed, error);
}

int PCM_CALL pcm_doc_metadata(pcm_doc *doc, const char *key, char *text, size_t capacity,
    size_t *needed, pcm_error *error)
{
    fz_context *ctx;
    pdf_obj *info;
    const char *value;

    reset_error(error);
    if (needed)
        *needed = 0;
    if (!doc || !key || !needed || (!text && capacity))
        return fail(error, PCM_INVALID, "A PDF document and metadata output are required");
    ctx = doc->ctx;
    fz_var(value);
    fz_try(ctx) {
        info = pdf_dict_get(ctx, pdf_trailer(ctx, doc->pdf), PDF_NAME(Info));
        value = pdf_to_text_string(ctx, pdf_dict_gets(ctx, info, key));
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return copy_utf8(value ? value : "", text, capacity, needed, error);
}
