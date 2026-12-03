#include "pcmp_reader_internal.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

enum {
    REDACT_MAX_REGIONS = 10000,
    REDACT_MAX_OBJECTS = 3000000,
    REDACT_MAX_WALK = 12000000,
    REDACT_MAX_DEPTH = 128,
    REDACT_MAX_PAGE_REGIONS = 4096,
    REDACT_MAX_ANNOTS = 10000,
    REDACT_PROOF_EDGE = 1536
};

typedef struct redact_plan {
    fz_context *ctx;
    pdf_document *doc;
    unsigned char *sensitive;
    size_t original_xrefs;
    int warnings;
    size_t work;
    pcm_cancel_fn cancel;
    void *user;
} redact_plan;

typedef struct redact_inspector {
    pdf_processor base;
    redact_plan *plan;
    pdf_obj *resources;
    const pcm_redaction *areas;
    size_t count;
    fz_matrix ctm, stack[REDACT_MAX_DEPTH];
    int depth;
} redact_inspector;

static fz_rect area_rect(const pcm_redaction *area)
{
    return fz_make_rect(area->box.left, area->box.bottom, area->box.right, area->box.top);
}

static int touches(fz_rect r, const pcm_redaction *areas, size_t count)
{
    for (size_t i = 0; i < count; ++i)
        if (!fz_is_empty_rect(fz_intersect_rect(r, area_rect(&areas[i]))))
            return 1;
    return 0;
}

static void check_cancel(redact_plan *plan)
{
    if (plan->cancel && plan->cancel(plan->user))
        fz_throw(plan->ctx, FZ_ERROR_ABORT, "Redaction export cancelled");
}

static void record_warning(void *user, const char *message)
{
    redact_plan *plan = user;
    (void)message;
    plan->warnings = 1;
}

static void require_clean(redact_plan *plan, const char *operation)
{
    fz_flush_warnings(plan->ctx);
    if (plan->warnings)
        fz_throw(plan->ctx, FZ_ERROR_FORMAT, "%s reported unreadable PDF content. No redacted copy was created.", operation);
}

static void remember(redact_plan *plan, pdf_obj *object)
{
    int number = pdf_to_num(plan->ctx, object);
    if (number > 0 && (size_t)number < plan->original_xrefs)
        plan->sensitive[number] = 1;
}

static int sensitive(redact_plan *plan, pdf_obj *object)
{
    int number = pdf_to_num(plan->ctx, object);
    return number > 0 && (size_t)number < plan->original_xrefs && plan->sensitive[number];
}

static void verify_reachability(redact_plan *plan, pdf_obj *object, unsigned char *seen,
    size_t xrefs, int depth)
{
    fz_context *ctx = plan->ctx;
    int number;

    if (!object)
        return;
    if (++plan->work > REDACT_MAX_WALK || depth > REDACT_MAX_DEPTH)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The references remaining after redaction exceed the verification limit");
    if ((plan->work & 8191) == 0)
        check_cancel(plan);
    if (pdf_is_indirect(ctx, object)) {
        number = pdf_to_num(ctx, object);
        if (number <= 0 || (size_t)number >= xrefs)
            fz_throw(ctx, FZ_ERROR_FORMAT, "The redacted copy contains an invalid object reference");
        if (sensitive(plan, object))
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED,
                "Content under a mark is shared elsewhere in the PDF. Use the image-only redacted copy for this document.");
        if (seen[number])
            return;
        seen[number] = 1;
        object = pdf_resolve_indirect(ctx, object);
    }
    if (pdf_is_dict(ctx, object))
        for (int i = 0, count = pdf_dict_len(ctx, object); i < count; ++i)
            verify_reachability(plan, pdf_dict_get_val(ctx, object, i), seen, xrefs, depth + 1);
    else if (pdf_is_array(ctx, object))
        for (int i = 0, count = pdf_array_len(ctx, object); i < count; ++i)
            verify_reachability(plan, pdf_array_get(ctx, object, i), seen, xrefs, depth + 1);
}

static void inspector_save(fz_context *ctx, pdf_processor *proc)
{
    redact_inspector *inspect = (redact_inspector *)proc;
    if (inspect->depth == REDACT_MAX_DEPTH)
        fz_throw(ctx, FZ_ERROR_LIMIT, "Page graphics state is nested too deeply to redact");
    inspect->stack[inspect->depth++] = inspect->ctm;
}

static void inspector_restore(fz_context *ctx, pdf_processor *proc)
{
    redact_inspector *inspect = (redact_inspector *)proc;
    if (inspect->depth == 0)
        fz_throw(ctx, FZ_ERROR_FORMAT, "Page graphics state is unbalanced");
    inspect->ctm = inspect->stack[--inspect->depth];
}

static void inspector_matrix(fz_context *ctx, pdf_processor *proc,
    float a, float b, float c, float d, float e, float f)
{
    redact_inspector *inspect = (redact_inspector *)proc;
    if (!isfinite(a) || !isfinite(b) || !isfinite(c) || !isfinite(d) || !isfinite(e) || !isfinite(f))
        fz_throw(ctx, FZ_ERROR_FORMAT, "Page content uses an invalid transformation");
    inspect->ctm = fz_concat(fz_make_matrix(a, b, c, d, e, f), inspect->ctm);
}

static void inspector_inline(fz_context *ctx, pdf_processor *proc, fz_image *image, const char *colorspace)
{
    redact_inspector *inspect = (redact_inspector *)proc;
    (void)image;
    (void)colorspace;
    if (touches(fz_transform_rect(fz_unit_rect, inspect->ctm), inspect->areas, inspect->count))
        fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "A redaction touches an inline image. Use the image-only redacted copy.");
}

static int has_image_filter(fz_context *ctx, pdf_obj *image, pdf_obj *filter_type)
{
    pdf_obj *filter = pdf_dict_get(ctx, image, PDF_NAME(Filter));
    if (pdf_name_eq(ctx, filter, filter_type))
        return 1;
    for (int i = 0, count = pdf_array_len(ctx, filter); i < count; ++i)
        if (pdf_name_eq(ctx, pdf_array_get(ctx, filter, i), filter_type))
            return 1;
    return 0;
}

static void inspector_image(fz_context *ctx, pdf_processor *proc, const char *name, fz_image *image)
{
    redact_inspector *inspect = (redact_inspector *)proc;
    pdf_obj *reference;

    if (!touches(fz_transform_rect(fz_unit_rect, inspect->ctm), inspect->areas, inspect->count))
        return;
    reference = pdf_dict_gets(ctx, pdf_dict_get(ctx, inspect->resources, PDF_NAME(XObject)), name);
    if (!image || !pdf_is_indirect(ctx, reference))
        fz_throw(ctx, FZ_ERROR_FORMAT, "A marked image is missing its source reference");
    if (image->mask || image->imagemask || pdf_dict_get(ctx, reference, PDF_NAME(Mask)) ||
        pdf_dict_get(ctx, reference, PDF_NAME(SMask)) || pdf_dict_gets(ctx, reference, "Alternates") ||
        pdf_dict_gets(ctx, reference, "OPI") || has_image_filter(ctx, reference, PDF_NAME(JBIG2Decode)))
        fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "A redaction touches a masked or shared-codec image. Use the image-only redacted copy.");
    if (image->w < 1 || image->h < 1 || (size_t)image->w * image->h > PCM_MAX_PIXELS)
        fz_throw(ctx, FZ_ERROR_LIMIT, "A marked image exceeds the redaction pixel limit");
    remember(inspect->plan, reference);
}

static void inspector_form(fz_context *ctx, pdf_processor *proc, const char *name, pdf_obj *form)
{
    redact_inspector *inspect = (redact_inspector *)proc;
    fz_rect box = pdf_dict_get_rect(ctx, form, PDF_NAME(BBox));
    fz_matrix combined = fz_concat(pdf_dict_get_matrix(ctx, form, PDF_NAME(Matrix)), inspect->ctm);
    (void)name;

    if (fz_is_empty_rect(box) || touches(fz_transform_rect(box, combined), inspect->areas, inspect->count))
        fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "A redaction touches grouped page artwork. Use the image-only redacted copy.");
}

static void inspector_marked(fz_context *ctx, pdf_processor *proc, const char *tag,
    pdf_obj *source, pdf_obj *resolved)
{
    (void)proc;
    if (strcmp(tag, "PCMark") == 0 && strcmp(pdf_to_name(ctx, source), "Redaction") == 0)
        return;
    if (strcmp(tag, "OC") == 0)
        fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This page has optional content layers. Use the image-only redacted copy.");
    if (!pdf_is_dict(ctx, resolved) || pdf_dict_get(ctx, resolved, PDF_NAME(ActualText)) ||
        pdf_dict_get(ctx, resolved, PDF_NAME(Alt)) || pdf_dict_gets(ctx, resolved, "E"))
        fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This page contains replacement descriptions. Use the image-only redacted copy.");
}

static void inspect_content(redact_plan *plan, pdf_page *page,
    const pcm_redaction *areas, size_t count)
{
    fz_context *ctx = plan->ctx;
    redact_inspector *inspect = NULL;
    pdf_obj *contents = pdf_page_contents(ctx, page);
    pdf_obj *resources = pdf_page_resources(ctx, page);
    pdf_obj *fonts = pdf_dict_get(ctx, resources, PDF_NAME(Font));
    pdf_obj *graphic = pdf_dict_get(ctx, resources, PDF_NAME(ExtGState));
    pdf_obj *images = pdf_dict_get(ctx, resources, PDF_NAME(XObject));
    pdf_obj *properties = pdf_dict_get(ctx, resources, PDF_NAME(Properties));

    if (pdf_dict_len(ctx, pdf_dict_get(ctx, resources, PDF_NAME(Pattern))) ||
        pdf_dict_len(ctx, pdf_dict_get(ctx, resources, PDF_NAME(Shading))))
        fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This page uses patterns or shading. Use the image-only redacted copy.");
    for (int i = 0, n = pdf_dict_len(ctx, fonts); i < n; ++i)
        if (pdf_name_eq(ctx, pdf_dict_get(ctx, pdf_dict_get_val(ctx, fonts, i), PDF_NAME(Subtype)), PDF_NAME(Type3)))
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This page uses a Type 3 font. Use the image-only redacted copy.");
    for (int i = 0, n = pdf_dict_len(ctx, graphic); i < n; ++i)
        if (pdf_is_dict(ctx, pdf_dict_get(ctx, pdf_dict_get_val(ctx, graphic, i), PDF_NAME(SMask))))
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This page uses a transparency mask. Use the image-only redacted copy.");
    for (int i = 0, n = pdf_dict_len(ctx, images); i < n; ++i)
        if (pdf_dict_get(ctx, pdf_dict_get_val(ctx, images, i), PDF_NAME(OC)))
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This page uses artwork in optional content layers. Use the image-only redacted copy.");
    for (int i = 0, n = pdf_dict_len(ctx, properties); i < n; ++i) {
        pdf_obj *type = pdf_dict_get(ctx, pdf_dict_get_val(ctx, properties, i), PDF_NAME(Type));
        if (pdf_name_eq(ctx, type, PDF_NAME(OCG)) || pdf_name_eq(ctx, type, PDF_NAME(OCMD)))
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This page uses optional content layers. Use the image-only redacted copy.");
    }

    if (pdf_is_array(ctx, contents))
        for (int i = 0, n = pdf_array_len(ctx, contents); i < n; ++i)
            remember(plan, pdf_array_get(ctx, contents, i));
    remember(plan, contents);

    fz_var(inspect);
    fz_try(ctx) {
        inspect = pdf_new_processor(ctx, sizeof(*inspect));
        inspect->plan = plan;
        inspect->resources = resources;
        inspect->areas = areas;
        inspect->count = count;
        inspect->ctm = fz_identity;
        inspect->base.requirements = PDF_PROCESSOR_REQUIRES_DECODED_IMAGES;
        inspect->base.op_q = inspector_save;
        inspect->base.op_Q = inspector_restore;
        inspect->base.op_cm = inspector_matrix;
        inspect->base.op_BI = inspector_inline;
        inspect->base.op_Do_image = inspector_image;
        inspect->base.op_Do_form = inspector_form;
        inspect->base.op_BDC = inspector_marked;
        inspect->base.op_DP = inspector_marked;
        pdf_process_contents(ctx, &inspect->base, plan->doc, resources, contents, NULL, NULL);
        pdf_close_processor(ctx, &inspect->base);
        require_clean(plan, "Redaction inspection");
    }
    fz_always(ctx) {
        pdf_drop_processor(ctx, inspect ? &inspect->base : NULL);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
}

static fz_rect annotation_box(fz_context *ctx, pdf_obj *annot)
{
    pdf_obj *object = pdf_dict_get(ctx, annot, PDF_NAME(Rect));
    if (pdf_array_len(ctx, object) != 4)
        fz_throw(ctx, FZ_ERROR_FORMAT, "An annotation has no readable rectangle and could not be checked for redaction");
    for (int i = 0; i < 4; ++i) {
        pdf_obj *coordinate = pdf_array_get(ctx, object, i);
        if (!pdf_is_number(ctx, coordinate) || !isfinite(pdf_to_real(ctx, coordinate)))
            fz_throw(ctx, FZ_ERROR_FORMAT, "An annotation has invalid coordinates");
    }
    return pdf_to_rect(ctx, object);
}

static void remember_appearance(redact_plan *plan, pdf_obj *object, int depth)
{
    fz_context *ctx = plan->ctx;
    if (depth > 8)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The redacted annotation appearance is nested too deeply");
    if (pdf_is_stream(ctx, object))
        remember(plan, object);
    else if (pdf_is_dict(ctx, object))
        for (int i = 0, n = pdf_dict_len(ctx, object); i < n; ++i)
            remember_appearance(plan, pdf_dict_get_val(ctx, object, i), depth + 1);
}

static void remember_annotation(redact_plan *plan, pdf_obj *annotation)
{
    fz_context *ctx = plan->ctx;
    if (!pdf_is_indirect(ctx, annotation))
        fz_throw(ctx, FZ_ERROR_FORMAT, "A marked annotation has no indirect reference");
    remember(plan, annotation);
    remember(plan, pdf_dict_get(ctx, annotation, PDF_NAME(Popup)));
    remember(plan, pdf_dict_get(ctx, annotation, PDF_NAME(Contents)));
    remember(plan, pdf_dict_get(ctx, annotation, PDF_NAME(RC)));
    remember(plan, pdf_dict_get(ctx, annotation, PDF_NAME(V)));
    remember(plan, pdf_dict_get(ctx, annotation, PDF_NAME(DV)));
    remember_appearance(plan, pdf_dict_get(ctx, annotation, PDF_NAME(AP)), 0);
}

static void prepare_annotations(redact_plan *plan, pdf_page *page,
    const pcm_redaction *areas, size_t count)
{
    fz_context *ctx = plan->ctx;
    pdf_obj *annots = pdf_dict_get(ctx, page->obj, PDF_NAME(Annots));
    int n = pdf_array_len(ctx, annots);
    if (n > REDACT_MAX_ANNOTS)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The page exceeds the redaction annotation limit");
    for (int i = 0; i < n; ++i) {
        pdf_obj *annotation = pdf_array_get(ctx, annots, i);
        pdf_obj *subtype = pdf_dict_get(ctx, annotation, PDF_NAME(Subtype));
        if (!pdf_is_name(ctx, subtype))
            continue;
        if (pdf_name_eq(ctx, subtype, PDF_NAME(Redact)) ||
            (!pdf_name_eq(ctx, subtype, PDF_NAME(Popup)) &&
                touches(annotation_box(ctx, annotation), areas, count)))
            remember_annotation(plan, annotation);
    }
}

static void remove_annotations(redact_plan *plan, pdf_page *page)
{
    fz_context *ctx = plan->ctx;
    pdf_obj *annots = pdf_dict_get(ctx, page->obj, PDF_NAME(Annots));
    pdf_obj *root = pdf_dict_get(ctx, pdf_trailer(ctx, plan->doc), PDF_NAME(Root));
    pdf_obj *form = pdf_dict_get(ctx, root, PDF_NAME(AcroForm));
    pdf_annot *item, *next;

    for (item = pdf_first_annot(ctx, page); item; item = next) {
        pdf_obj *object = pdf_annot_obj(ctx, item);
        next = pdf_next_annot(ctx, item);
        if (!sensitive(plan, object) || pdf_annot_type(ctx, item) == PDF_ANNOT_REDACT)
            continue;
        pdf_delete_annot(ctx, page, item);
    }
    for (item = pdf_first_widget(ctx, page); item; item = next) {
        pdf_obj *object = pdf_annot_obj(ctx, item);
        pdf_obj *parent, *order;
        int position;
        next = pdf_next_widget(ctx, item);
        if (!sensitive(plan, object))
            continue;
        parent = pdf_dict_get(ctx, object, PDF_NAME(Parent));
        if (pdf_array_len(ctx, pdf_dict_get(ctx, parent, PDF_NAME(Kids))) > 1)
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "A marked form field is used by other widgets. Use the image-only redacted copy.");
        if (parent)
            remember(plan, parent);
        order = pdf_dict_get(ctx, form, PDF_NAME(CO));
        for (position = pdf_array_len(ctx, order) - 1; position >= 0; --position)
            if (sensitive(plan, pdf_array_get(ctx, order, position)))
                pdf_array_delete(ctx, order, position);
        pdf_delete_annot(ctx, page, item);
    }
    for (int i = pdf_array_len(ctx, annots) - 1; i >= 0; --i) {
        pdf_obj *object = pdf_array_get(ctx, annots, i);
        if (sensitive(plan, object) && !pdf_name_eq(ctx,
            pdf_dict_get(ctx, object, PDF_NAME(Subtype)), PDF_NAME(Redact)))
            pdf_array_delete(ctx, annots, i);
    }
}

static int reply_to_redacted(redact_plan *plan, pdf_obj *annotation)
{
    fz_context *ctx = plan->ctx;
    pdf_obj *thread = pdf_dict_get(ctx, annotation, PDF_NAME(IRT));
    for (int depth = 0; thread && depth < REDACT_MAX_DEPTH; ++depth) {
        if (sensitive(plan, thread))
            return 1;
        thread = pdf_dict_get(ctx, thread, PDF_NAME(IRT));
    }
    return 0;
}

static void remove_replies(redact_plan *plan)
{
    fz_context *ctx = plan->ctx;
    int count = pdf_count_pages(ctx, plan->doc);
    for (int page = 0; page < count; ++page) {
        pdf_obj *object = pdf_lookup_page_obj(ctx, plan->doc, page);
        pdf_obj *annots = pdf_dict_get(ctx, object, PDF_NAME(Annots));
        int i = pdf_array_len(ctx, annots);
        if (i > REDACT_MAX_ANNOTS)
            fz_throw(ctx, FZ_ERROR_LIMIT, "A page exceeds the redaction annotation limit");
        while (i > 0) {
            pdf_obj *annotation = pdf_array_get(ctx, annots, --i);
            pdf_obj *parent = pdf_dict_get(ctx, annotation, PDF_NAME(Parent));
            if (reply_to_redacted(plan, annotation) ||
                (pdf_name_eq(ctx, pdf_dict_get(ctx, annotation, PDF_NAME(Subtype)), PDF_NAME(Popup)) &&
                    parent && (sensitive(plan, parent) || reply_to_redacted(plan, parent)))) {
                remember_annotation(plan, annotation);
                pdf_array_delete(ctx, annots, i);
            }
        }
        if ((page & 127) == 0)
            check_cancel(plan);
    }
}

static fz_pixmap *render_proof(redact_plan *plan, pdf_page *page, fz_matrix zoom)
{
    fz_context *ctx = plan->ctx;
    fz_rect bounds = pdf_bound_page(ctx, page, FZ_CROP_BOX);
    fz_irect pixel_bounds = fz_round_rect(fz_transform_rect(bounds, zoom));
    fz_pixmap *image = NULL;
    fz_device *device = NULL;
    fz_cookie cookie = {0};

    fz_var(image);
    fz_var(device);
    fz_try(ctx) {
        image = fz_new_pixmap_with_bbox(ctx, fz_device_rgb(ctx), pixel_bounds, NULL, 0);
        fz_clear_pixmap_with_value(ctx, image, 255);
        device = fz_new_draw_device(ctx, zoom, image);
        pdf_run_page_contents(ctx, page, device, fz_identity, &cookie);
        fz_close_device(ctx, device);
        if (cookie.errors || cookie.incomplete)
            fz_throw(ctx, FZ_ERROR_FORMAT, "The page appearance could not be verified completely");
        require_clean(plan, "Redaction appearance check");
    }
    fz_always(ctx) {
        fz_drop_device(ctx, device);
    }
    fz_catch(ctx) {
        fz_drop_pixmap(ctx, image);
        fz_rethrow(ctx);
    }
    return image;
}

static void check_preserved_pixels(redact_plan *plan, fz_pixmap *before, fz_pixmap *after,
    fz_matrix to_pixels, const pcm_redaction *areas, size_t count)
{
    fz_context *ctx = plan->ctx;
    int width = fz_pixmap_width(ctx, before);
    int height = fz_pixmap_height(ctx, before);
    ptrdiff_t stride = fz_pixmap_stride(ctx, before);
    const unsigned char *old = fz_pixmap_samples(ctx, before);
    const unsigned char *now = fz_pixmap_samples(ctx, after);
    int16_t *coverage = NULL;

    if (width != fz_pixmap_width(ctx, after) || height != fz_pixmap_height(ctx, after) ||
        stride != fz_pixmap_stride(ctx, after) || stride != 3 * width)
        fz_throw(ctx, FZ_ERROR_FORMAT, "The page geometry changed during redaction");
    fz_var(coverage);
    fz_try(ctx) {
        size_t changed = 0;
        size_t mask_stride = (size_t)width + 1;
        fz_irect page = fz_make_irect(0, 0, width, height);
        coverage = fz_calloc(ctx, mask_stride * height, sizeof(*coverage));
        for (size_t i = 0; i < count; ++i) {
            fz_rect bounds = fz_transform_rect(area_rect(&areas[i]), to_pixels);
            fz_irect box = fz_intersect_irect(page, fz_round_rect(fz_expand_rect(bounds, 2)));
            for (int y = box.y0; y < box.y1; ++y) {
                int16_t *row = coverage + (size_t)y * mask_stride;
                ++row[box.x0];
                --row[box.x1];
            }
        }
        for (int y = 0; y < height; ++y) {
            int covered = 0;
            for (int x = 0; x < width; ++x) {
                size_t index = (size_t)y * stride + (size_t)x * 3;
                covered += coverage[(size_t)y * mask_stride + x];
                if (covered || (abs((int)old[index] - now[index]) <= 12 &&
                    abs((int)old[index + 1] - now[index + 1]) <= 12 &&
                    abs((int)old[index + 2] - now[index + 2]) <= 12))
                    continue;
                if (++changed > 8)
                    fz_throw(ctx, FZ_ERROR_UNSUPPORTED,
                        "Redaction changed visible content outside the marks. Use the image-only redacted copy.");
            }
            if ((y & 127) == 0)
                check_cancel(plan);
        }
    }
    fz_always(ctx) {
        fz_free(ctx, coverage);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
}

static void check_redacted_text(redact_plan *plan, pdf_page *page,
    const pcm_redaction *areas, size_t count)
{
    fz_context *ctx = plan->ctx;
    fz_stext_page *text = NULL;
    fz_device *device = NULL;
    fz_cookie cookie = {0};
    fz_stext_options options = {0};
    fz_matrix page_ctm, inverse;

    pdf_page_transform(ctx, page, NULL, &page_ctm);
    if (fz_try_invert_matrix(&inverse, page_ctm))
        fz_throw(ctx, FZ_ERROR_FORMAT, "The redacted page has invalid coordinates");
    options.flags = FZ_STEXT_IGNORE_ACTUALTEXT;
    fz_var(text);
    fz_var(device);
    fz_try(ctx) {
        fz_stext_block *block;
        text = fz_new_stext_page(ctx, pdf_bound_page(ctx, page, FZ_CROP_BOX));
        device = fz_new_stext_device(ctx, text, &options);
        pdf_run_page_contents(ctx, page, device, fz_identity, &cookie);
        fz_close_device(ctx, device);
        if (cookie.errors || cookie.incomplete)
            fz_throw(ctx, FZ_ERROR_FORMAT, "The redacted page could not be read back completely");
        for (block = text->first_block; block; block = block->next) {
            if (block->type != FZ_STEXT_BLOCK_TEXT)
                continue;
            for (fz_stext_line *line = block->u.t.first_line; line; line = line->next)
                for (fz_stext_char *ch = line->first_char; ch; ch = ch->next) {
                    fz_rect r;
                    if (ch->c <= 32 || ch->c == 0xa0 || (ch->flags & FZ_STEXT_SYNTHETIC))
                        continue;
                    r = fz_rect_from_quad(fz_transform_quad(ch->quad, inverse));
                    if (touches(r, areas, count))
                        fz_throw(ctx, FZ_ERROR_FORMAT, "Verification found readable text under a redaction mark.");
                }
        }
        require_clean(plan, "Redaction verification");
    }
    fz_always(ctx) {
        fz_drop_device(ctx, device);
        fz_drop_stext_page(ctx, text);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
}

static void fill_marks(fz_context *ctx, pdf_page *page, const pcm_redaction *areas, size_t count)
{
    pdf_document *doc = page->doc;
    pdf_obj *contents = pdf_page_contents(ctx, page);
    pdf_obj *array = NULL;
    fz_buffer *paint = NULL;
    fz_var(array);
    fz_var(paint);
    fz_try(ctx) {
        paint = fz_new_buffer(ctx, 4096);
        fz_append_string(ctx, paint, "/PCMark /Redaction BDC\n");
        for (size_t i = 0; i < count; ++i) {
            fz_rect r = area_rect(&areas[i]);
            uint32_t color = areas[i].rgb;
            fz_append_printf(ctx, paint, "q\n%g %g %g rg\n%g %g %g %g re f\nQ\n",
                ((color >> 16) & 255) / 255.0, ((color >> 8) & 255) / 255.0, (color & 255) / 255.0,
                r.x0, r.y0, r.x1 - r.x0, r.y1 - r.y0);
        }
        fz_append_string(ctx, paint, "EMC\n");
        array = pdf_new_array(ctx, doc, 2);
        pdf_array_push(ctx, array, contents);
        pdf_array_push_drop(ctx, array, pdf_add_stream(ctx, doc, paint, NULL, 0));
        pdf_dict_put(ctx, page->obj, PDF_NAME(Contents), array);
    }
    fz_always(ctx) {
        fz_drop_buffer(ctx, paint);
        pdf_drop_obj(ctx, array);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
}

static void redact_page_content(redact_plan *plan, const pcm_redaction *areas, size_t count)
{
    fz_context *ctx = plan->ctx;
    pdf_page *page = NULL;
    fz_pixmap *before = NULL, *after = NULL;
    pdf_redact_options options = {0, PDF_REDACT_IMAGE_PIXELS,
        PDF_REDACT_LINE_ART_REMOVE_IF_TOUCHED, PDF_REDACT_TEXT_REMOVE};

    check_cancel(plan);
    fz_var(page);
    fz_var(before);
    fz_var(after);
    fz_try(ctx) {
        fz_rect crop, display;
        fz_matrix transform, zoom;
        float edge, factor;
        page = pdf_load_page(ctx, plan->doc, areas[0].page);
        pdf_page_transform(ctx, page, &crop, &transform);
        for (size_t i = 0; i < count; ++i)
            if (fz_is_empty_rect(fz_intersect_rect(crop, area_rect(&areas[i]))))
                fz_throw(ctx, FZ_ERROR_ARGUMENT, "A redaction mark lies outside its page");
        inspect_content(plan, page, areas, count);
        prepare_annotations(plan, page, areas, count);
        display = pdf_bound_page(ctx, page, FZ_CROP_BOX);
        edge = fmaxf(display.x1 - display.x0, display.y1 - display.y0);
        if (!isfinite(edge) || edge <= 0)
            fz_throw(ctx, FZ_ERROR_FORMAT, "The redacted page has invalid dimensions");
        factor = fminf(1.0f, REDACT_PROOF_EDGE / edge);
        zoom = fz_scale(factor, factor);
        before = render_proof(plan, page, zoom);
        remove_annotations(plan, page);
        if (!pdf_redact_page(ctx, plan->doc, page, &options))
            fz_throw(ctx, FZ_ERROR_ARGUMENT, "The selected page has no redaction marks");
        require_clean(plan, "Page redaction");
        check_redacted_text(plan, page, areas, count);
        after = render_proof(plan, page, zoom);
        check_preserved_pixels(plan, before, after, fz_concat(transform, zoom), areas, count);
        fill_marks(ctx, page, areas, count);
        check_cancel(plan);
    }
    fz_always(ctx) {
        fz_drop_pixmap(ctx, before);
        fz_drop_pixmap(ctx, after);
        pdf_drop_page(ctx, page);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
}

static void remove_metadata(redact_plan *plan)
{
    fz_context *ctx = plan->ctx;
    pdf_obj *trailer = pdf_trailer(ctx, plan->doc);
    pdf_obj *root = pdf_dict_get(ctx, trailer, PDF_NAME(Root));
    int n = pdf_count_pages(ctx, plan->doc);

    remember(plan, pdf_dict_get(ctx, trailer, PDF_NAME(Info)));
    pdf_dict_del(ctx, trailer, PDF_NAME(Info));
    remember(plan, pdf_dict_get(ctx, root, PDF_NAME(Metadata)));
    pdf_dict_del(ctx, root, PDF_NAME(Metadata));
    for (int i = 0; i < n; ++i) {
        pdf_obj *page = pdf_lookup_page_obj(ctx, plan->doc, i);
        remember(plan, pdf_dict_get(ctx, page, PDF_NAME(Metadata)));
        pdf_dict_del(ctx, page, PDF_NAME(Metadata));
    }
}

int PCM_CALL pcm_doc_redact(pcm_doc *doc, const pcm_redaction *areas, size_t count,
    pcm_cancel_fn cancel, void *user, pcm_buffer *out, pcm_error *error)
{
    fz_context *ctx;
    fz_buffer *buffer = NULL;
    fz_output *output = NULL;
    unsigned char *seen = NULL;
    redact_plan *plan;
    fz_warning_cb *old_warning;
    fz_error_cb *old_error;
    void *warning_user, *error_user;
    int status = PCM_OK;

    reset_error(error);
    if (out)
        memset(out, 0, sizeof(*out));
    if (!doc || !areas || !out || doc->refs != 1 || !count || count > REDACT_MAX_REGIONS)
        return fail(error, PCM_INVALID, "A PDF editing snapshot and redaction marks are required");
    for (size_t i = 0; i < count; ++i) {
        fz_rect r = area_rect(&areas[i]);
        if (areas[i].page < 0 || areas[i].page >= doc->count ||
            (i && areas[i - 1].page > areas[i].page) || fz_is_empty_rect(r) ||
            !isfinite(r.x0) || !isfinite(r.y0) || !isfinite(r.x1) || !isfinite(r.y1))
            return fail(error, PCM_RANGE, "A redaction mark has an invalid page or rectangle");
    }
    ctx = doc->ctx;
    plan = calloc(1, sizeof(*plan));
    if (!plan)
        return fail(error, PCM_ERROR, "Could not allocate the redaction plan");
    plan->ctx = ctx;
    plan->doc = doc->pdf;
    plan->cancel = cancel;
    plan->user = user;
    old_warning = fz_warning_callback(ctx, &warning_user);
    old_error = fz_error_callback(ctx, &error_user);
    fz_set_warning_callback(ctx, record_warning, plan);
    fz_set_error_callback(ctx, record_warning, plan);
    fz_var(buffer);
    fz_var(output);
    fz_var(seen);
    fz_var(status);
    fz_try(ctx) {
        pdf_obj *trailer = pdf_trailer(ctx, doc->pdf);
        pdf_obj *root = pdf_dict_get(ctx, trailer, PDF_NAME(Root));
        pdf_write_options write = pdf_default_write_options;
        size_t xrefs, length;
        unsigned char *data;

        if (doc->pdf->crypt)
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "Text-preserving redaction requires an unencrypted PDF");
        if (pdf_dict_get(ctx, root, PDF_NAME(StructTreeRoot)) || pdf_dict_getp(ctx, root, "AcroForm/XFA"))
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This PDF has document tags or XFA data. Use the image-only redacted copy.");
        plan->original_xrefs = (size_t)pdf_xref_len(ctx, doc->pdf);
        if (plan->original_xrefs == 0 || plan->original_xrefs > REDACT_MAX_OBJECTS)
            fz_throw(ctx, FZ_ERROR_LIMIT, "The document exceeds the redaction object limit");
        plan->sensitive = fz_calloc(ctx, plan->original_xrefs, sizeof(*plan->sensitive));
        for (size_t first = 0, last; first < count; first = last) {
            for (last = first + 1; last < count && areas[last].page == areas[first].page; ++last)
                continue;
            if (last - first > REDACT_MAX_PAGE_REGIONS)
                fz_throw(ctx, FZ_ERROR_LIMIT, "A page exceeds the redaction region limit");
            redact_page_content(plan, areas + first, last - first);
        }
        remove_replies(plan);
        remove_metadata(plan);
        xrefs = (size_t)pdf_xref_len(ctx, doc->pdf);
        if (xrefs > REDACT_MAX_OBJECTS)
            fz_throw(ctx, FZ_ERROR_LIMIT, "The redacted copy exceeds the object limit");
        seen = fz_calloc(ctx, xrefs, 1);
        verify_reachability(plan, trailer, seen, xrefs, 0);
        require_clean(plan, "Redacted object verification");
        check_cancel(plan);

        write.do_incremental = 0;
        write.do_garbage = 2;
        write.do_compress = 1;
        buffer = fz_new_buffer(ctx, 65536);
        output = fz_new_output_with_buffer(ctx, buffer);
        pdf_write_document(ctx, doc->pdf, output, &write);
        fz_close_output(ctx, output);
        require_clean(plan, "Redacted PDF write");
        length = fz_buffer_storage(ctx, buffer, &data);
        if (!length || length > PCM_MAX_BYTES)
            fz_throw(ctx, FZ_ERROR_LIMIT, "The redacted copy exceeds the output size limit");
        check_cancel(plan);
        out->length = length;
        out->owner = buffer;
        out->data = data;
        buffer = NULL;
    }
    fz_always(ctx) {
        fz_set_warning_callback(ctx, old_warning, warning_user);
        fz_set_error_callback(ctx, old_error, error_user);
        fz_drop_output(ctx, output);
        fz_drop_buffer(ctx, buffer);
        fz_free(ctx, plan->sensitive);
        fz_free(ctx, seen);
        free(plan);
    }
    fz_catch(ctx) {
        status = fail(error, fz_caught(ctx) == FZ_ERROR_ABORT ? PCM_CANCELLED : PCM_ERROR,
            fz_caught_message(ctx));
    }
    return status;
}
