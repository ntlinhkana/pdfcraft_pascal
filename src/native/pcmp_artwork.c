#include "pcmp_reader_internal.h"

#include <math.h>
#include <string.h>

int PCM_CALL pcm_doc_image(pcm_doc *doc, int32_t number, int32_t generation,
    pcm_buffer *out, int32_t *width, int32_t *height, pcm_error *error)
{
    fz_context *ctx;
    pdf_obj *object = NULL;
    fz_image *image = NULL;
    fz_device *device = NULL;
    fz_pixmap *pixmap = NULL;
    fz_buffer *buffer = NULL;

    reset_error(error);
    if (out)
        memset(out, 0, sizeof(*out));
    if (width)
        *width = 0;
    if (height)
        *height = 0;
    if (!doc || !out || !width || !height || number <= 0 || generation < 0)
        return fail(error, PCM_INVALID, "An indirect PDF image reference and output are required");
    ctx = doc->ctx;
    fz_var(object);
    fz_var(image);
    fz_var(device);
    fz_var(pixmap);
    fz_var(buffer);
    fz_try(ctx) {
        unsigned char *samples;
        size_t length;
        int stride, x, y;
        fz_matrix ctm;
        object = pdf_new_indirect(ctx, doc->pdf, number, generation);
        if (!pdf_is_stream(ctx, object) || !pdf_name_eq(ctx,
            pdf_dict_get(ctx, object, PDF_NAME(Subtype)), PDF_NAME(Image)))
            fz_throw(ctx, FZ_ERROR_ARGUMENT, "Select a raster image");
        image = pdf_load_image(ctx, doc->pdf, object);
        if (image->w < 1 || image->h < 1 || (size_t)image->w * image->h > PCM_MAX_PIXELS)
            fz_throw(ctx, FZ_ERROR_LIMIT, "Image dimensions exceed the pixel limit");
        pixmap = fz_new_pixmap(ctx, fz_device_bgr(ctx), image->w, image->h, NULL, 1);
        fz_clear_pixmap(ctx, pixmap);
        ctm = fz_scale((float)image->w, (float)image->h);
        device = fz_new_draw_device(ctx, fz_identity, pixmap);
        if (image->mask)
            fz_clip_image_mask(ctx, device, image->mask, ctm, fz_infinite_rect);
        if (image->imagemask) {
            const float black[] = {0};
            fz_fill_image_mask(ctx, device, image, ctm, fz_device_gray(ctx), black, 1,
                fz_default_color_params);
        } else {
            fz_fill_image(ctx, device, image, ctm, 1, fz_default_color_params);
        }
        if (image->mask)
            fz_pop_clip(ctx, device);
        fz_close_device(ctx, device);

        samples = fz_pixmap_samples(ctx, pixmap);
        stride = fz_pixmap_stride(ctx, pixmap);
        for (y = 0; y < image->h; ++y)
            for (x = 0; x < image->w; ++x) {
                unsigned char *p = samples + (size_t)y * stride + (size_t)x * 4;
                unsigned int alpha = p[3];
                if (alpha && alpha < 255)
                    for (int channel = 0; channel < 3; ++channel)
                        p[channel] = (unsigned char)((p[channel] * 255u + alpha / 2u) / alpha);
            }
        length = (size_t)image->w * image->h * 4;
        buffer = fz_new_buffer_from_copied_data(ctx, samples, length);
        out->length = fz_buffer_storage(ctx, buffer, &samples);
        out->owner = buffer;
        out->data = samples;
        *width = image->w;
        *height = image->h;
        buffer = NULL;
    }
    fz_always(ctx) {
        fz_drop_buffer(ctx, buffer);
        fz_drop_device(ctx, device);
        fz_drop_pixmap(ctx, pixmap);
        fz_drop_image(ctx, image);
        pdf_drop_obj(ctx, object);
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return PCM_OK;
}

static int flatten_visible(fz_context *ctx, pdf_annot *annot, int for_print)
{
    int flags = pdf_annot_flags(ctx, annot);
    enum pdf_annot_type type = pdf_annot_type(ctx, annot);
    if (type == PDF_ANNOT_LINK || type == PDF_ANNOT_POPUP || type == PDF_ANNOT_FILE_ATTACHMENT)
        return 0;
    if (flags & (PDF_ANNOT_IS_HIDDEN | PDF_ANNOT_IS_INVISIBLE))
        return 0;
    if (for_print)
        return (flags & PDF_ANNOT_IS_PRINT) != 0;
    return !(flags & PDF_ANNOT_IS_NO_VIEW);
}

static void bake_annotation(fz_context *ctx, pdf_annot *annot, pdf_obj *xobjects,
    pdf_obj *properties, fz_buffer *operators, int *next)
{
    pdf_obj *ap = pdf_annot_ap(ctx, annot);
    pdf_obj *oc;
    fz_matrix matrix;
    char name[32], layer[32];

    if (!pdf_is_stream(ctx, ap))
        fz_throw(ctx, FZ_ERROR_FORMAT, "A visible annotation has no appearance to flatten");
    matrix = pdf_annot_transform(ctx, annot);
    if (!isfinite(matrix.a) || !isfinite(matrix.b) || !isfinite(matrix.c) ||
        !isfinite(matrix.d) || !isfinite(matrix.e) || !isfinite(matrix.f))
        fz_throw(ctx, FZ_ERROR_FORMAT, "An annotation has invalid appearance geometry");
    do {
        fz_snprintf(name, sizeof(name), "PCFlatten%d", (*next)++);
    } while (pdf_dict_gets(ctx, xobjects, name));
    pdf_dict_puts(ctx, xobjects, name, ap);
    pdf_dict_put(ctx, ap, PDF_NAME(Type), PDF_NAME(XObject));
    pdf_dict_put(ctx, ap, PDF_NAME(Subtype), PDF_NAME(Form));

    oc = pdf_dict_get(ctx, pdf_annot_obj(ctx, annot), PDF_NAME(OC));
    if (oc) {
        do {
            fz_snprintf(layer, sizeof(layer), "PCFlattenLayer%d", (*next)++);
        } while (pdf_dict_gets(ctx, properties, layer));
        pdf_dict_puts(ctx, properties, layer, oc);
        fz_append_printf(ctx, operators, "/OC /%s BDC\n", layer);
    }
    fz_append_printf(ctx, operators, "q\n%g %g %g %g %g %g cm\n/%s Do\nQ\n",
        matrix.a, matrix.b, matrix.c, matrix.d, matrix.e, matrix.f, name);
    if (oc)
        fz_append_string(ctx, operators, "EMC\n");
}

static int flatten_page(fz_context *ctx, pdf_document *doc, int index, int for_print)
{
    pdf_page *page = NULL;
    pdf_obj *resources = NULL, *xobjects = NULL, *properties = NULL, *updated = NULL;
    fz_buffer *before = NULL, *after = NULL;
    int changed = 0;

    fz_var(page);
    fz_var(resources);
    fz_var(xobjects);
    fz_var(properties);
    fz_var(updated);
    fz_var(before);
    fz_var(after);
    fz_var(changed);
    fz_try(ctx) {
        pdf_annot *annot, *next;
        pdf_obj *inherited, *contents, *root, *form;
        int prepend, append, name = 1;
        page = pdf_load_page(ctx, doc, index);
        inherited = pdf_page_resources(ctx, page);
        contents = pdf_dict_get(ctx, page->obj, PDF_NAME(Contents));
        resources = pdf_is_dict(ctx, inherited) ? pdf_copy_dict(ctx, inherited) :
            pdf_new_dict(ctx, doc, 4);
        inherited = pdf_dict_get(ctx, resources, PDF_NAME(XObject));
        xobjects = pdf_is_dict(ctx, inherited) ? pdf_copy_dict(ctx, inherited) :
            pdf_new_dict(ctx, doc, 8);
        inherited = pdf_dict_get(ctx, resources, PDF_NAME(Properties));
        properties = pdf_is_dict(ctx, inherited) ? pdf_copy_dict(ctx, inherited) :
            pdf_new_dict(ctx, doc, 4);
        after = fz_new_buffer(ctx, 512);

        for (annot = pdf_first_annot(ctx, page); annot; annot = pdf_next_annot(ctx, annot))
            if (flatten_visible(ctx, annot, for_print))
                pdf_annot_request_synthesis(ctx, annot);
        for (annot = pdf_first_widget(ctx, page); annot; annot = pdf_next_widget(ctx, annot))
            if (flatten_visible(ctx, annot, for_print) && !pdf_widget_is_signed(ctx, annot))
                pdf_annot_request_synthesis(ctx, annot);
        pdf_update_page(ctx, page);
        pdf_count_q_balance(ctx, doc, resources, contents, &prepend, &append);
        if (prepend < 0 || append < 0 || prepend > 2048 || append > 2048)
            fz_throw(ctx, FZ_ERROR_FORMAT, "The page has unbalanced graphics state");
        for (int i = 0; i <= append; ++i)
            fz_append_string(ctx, after, "Q\n");

        for (annot = pdf_first_annot(ctx, page); annot; annot = next) {
            next = pdf_next_annot(ctx, annot);
            if (!flatten_visible(ctx, annot, for_print))
                continue;
            bake_annotation(ctx, annot, xobjects, properties, after, &name);
            pdf_delete_annot(ctx, page, annot);
            changed = 1;
        }
        root = pdf_dict_get(ctx, pdf_trailer(ctx, doc), PDF_NAME(Root));
        form = pdf_dict_get(ctx, root, PDF_NAME(AcroForm));
        for (annot = pdf_first_widget(ctx, page); annot; annot = next) {
            pdf_obj *calculate, *widget;
            int location;
            next = pdf_next_widget(ctx, annot);
            if (!flatten_visible(ctx, annot, for_print) || pdf_widget_is_signed(ctx, annot))
                continue;
            bake_annotation(ctx, annot, xobjects, properties, after, &name);
            calculate = pdf_dict_get(ctx, form, PDF_NAME(CO));
            widget = pdf_annot_obj(ctx, annot);
            location = pdf_array_find(ctx, calculate, widget);
            if (location >= 0)
                pdf_array_delete(ctx, calculate, location);
            pdf_delete_annot(ctx, page, annot);
            changed = 1;
        }
        if (changed) {
            pdf_dict_put(ctx, resources, PDF_NAME(XObject), xobjects);
            if (pdf_dict_len(ctx, properties) != 0)
                pdf_dict_put(ctx, resources, PDF_NAME(Properties), properties);
            pdf_dict_put(ctx, page->obj, PDF_NAME(Resources), resources);

            before = fz_new_buffer(ctx, 128);
            for (int i = 0; i <= prepend; ++i)
                fz_append_string(ctx, before, "q\n");
            updated = pdf_new_array(ctx, doc, 4);
            pdf_array_push_drop(ctx, updated, pdf_add_stream(ctx, doc, before, NULL, 0));
            if (pdf_is_array(ctx, contents)) {
                int count = pdf_array_len(ctx, contents);
                for (int i = 0; i < count; ++i)
                    pdf_array_push(ctx, updated, pdf_array_get(ctx, contents, i));
            } else if (pdf_is_stream(ctx, contents)) {
                pdf_array_push(ctx, updated, contents);
            }
            pdf_array_push_drop(ctx, updated, pdf_add_stream(ctx, doc, after, NULL, 0));
            pdf_dict_put(ctx, page->obj, PDF_NAME(Contents), updated);
        }
    }
    fz_always(ctx) {
        fz_drop_buffer(ctx, before);
        fz_drop_buffer(ctx, after);
        pdf_drop_obj(ctx, updated);
        pdf_drop_obj(ctx, resources);
        pdf_drop_obj(ctx, xobjects);
        pdf_drop_obj(ctx, properties);
        pdf_drop_page(ctx, page);
    }
    fz_catch(ctx) {
        fz_rethrow(ctx);
    }
    return changed;
}

int PCM_CALL pcm_doc_flatten(pcm_doc *doc, const int32_t *pages, size_t count,
    int32_t for_print, pcm_buffer *out, pcm_error *error)
{
    fz_context *ctx;
    fz_buffer *buffer = NULL;
    fz_output *output = NULL;
    int changed = 0;

    reset_error(error);
    if (out)
        memset(out, 0, sizeof(*out));
    if (!doc || !pages || !out || count == 0 || count > (size_t)doc->count || doc->refs != 1)
        return fail(error, PCM_INVALID, "A PDF editing snapshot without open pages and a page selection are required");
    for (size_t i = 0; i < count; ++i)
        if (pages[i] < 0 || pages[i] >= doc->count)
            return fail(error, PCM_RANGE, "Page number is out of range");
    ctx = doc->ctx;
    fz_var(buffer);
    fz_var(output);
    fz_var(changed);
    fz_try(ctx) {
        for (size_t i = 0; i < count; ++i)
            changed |= flatten_page(ctx, doc->pdf, pages[i], for_print != 0);
        if (changed) {
            pdf_write_options options = pdf_default_write_options;
            unsigned char *data;
            size_t length;
            options.do_encrypt = PDF_ENCRYPT_KEEP;
            options.do_compress = 1;
            options.do_incremental = pdf_can_be_saved_incrementally(ctx, doc->pdf) &&
                !doc->pdf->has_linearization_object;
            buffer = fz_new_buffer(ctx, 65536);
            output = fz_new_output_with_buffer(ctx, buffer);
            pdf_write_document(ctx, doc->pdf, output, &options);
            fz_close_output(ctx, output);
            length = fz_buffer_storage(ctx, buffer, &data);
            if (!length || length > PCM_MAX_BYTES)
                fz_throw(ctx, FZ_ERROR_LIMIT, "Flattened PDF exceeds the output size limit");
            out->length = length;
            out->owner = buffer;
            out->data = data;
            buffer = NULL;
        }
    }
    fz_always(ctx) {
        fz_drop_output(ctx, output);
        fz_drop_buffer(ctx, buffer);
    }
    fz_catch(ctx) {
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    }
    return PCM_OK;
}
