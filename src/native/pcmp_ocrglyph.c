#include "pcmp_ocrglyph.h"

#include <mupdf/fitz.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

struct pcm_ocr_glyphs {
    fz_context *ctx;
    fz_font *base;
};

static void quiet(void *unused, const char *message)
{
    (void)unused;
    (void)message;
}

static int fail(pcm_error *error, int status, const char *message)
{
    if (error)
        snprintf(error->message, sizeof(error->message), "%s", message);
    return status;
}

static void move_to(fz_context *ctx, void *path, float x, float y)
{
    fz_append_printf(ctx, path, "%g %g m\n", x, y);
}

static void line_to(fz_context *ctx, void *path, float x, float y)
{
    fz_append_printf(ctx, path, "%g %g l\n", x, y);
}

static void curve_to(fz_context *ctx, void *path,
    float x1, float y1, float x2, float y2, float x3, float y3)
{
    fz_append_printf(ctx, path, "%g %g %g %g %g %g c\n", x1, y1, x2, y2, x3, y3);
}

static void close_path(fz_context *ctx, void *path)
{
    fz_append_string(ctx, path, "h\n");
}

int PCM_CALL pcm_ocr_glyphs_open_v1(pcm_ocr_glyphs **out, pcm_error *error)
{
    if (!out)
        return fail(error, PCM_INVALID, "Missing OCR glyph context output");
    *out = NULL;
    pcm_ocr_glyphs *fonts = calloc(1, sizeof(*fonts));
    if (!fonts)
        return fail(error, PCM_ERROR, "Could not allocate the OCR glyph context");
    fz_context *ctx = fz_new_context(NULL, NULL, FZ_STORE_DEFAULT);
    if (!ctx) {
        free(fonts);
        return fail(error, PCM_ERROR, "Could not initialize the OCR glyph context");
    }
    fonts->ctx = ctx;
    fz_set_warning_callback(ctx, quiet, NULL);
    fz_set_error_callback(ctx, quiet, NULL);
    fz_try(ctx)
        fonts->base = fz_new_base14_font(ctx, "Helvetica");
    fz_catch(ctx) {
        int status = fail(error, PCM_ERROR, fz_caught_message(ctx));
        pcm_ocr_glyphs_drop(fonts);
        return status;
    }
    *out = fonts;
    return PCM_OK;
}

int PCM_CALL pcm_ocr_glyph_read(pcm_ocr_glyphs *fonts, uint32_t unicode,
    pcm_ocr_glyph *out, pcm_error *error)
{
    static const fz_path_walker walker = {
        .moveto = move_to, .lineto = line_to, .curveto = curve_to, .closepath = close_path
    };
    if (!out)
        return fail(error, PCM_INVALID, "Missing OCR glyph output");
    memset(out, 0, sizeof(*out));
    if (!fonts || unicode > 0x10ffff || (unicode >= 0xd800 && unicode <= 0xdfff))
        return fail(error, PCM_INVALID, "Invalid Unicode scalar for an OCR glyph");

    fz_context *ctx = fonts->ctx;
    fz_path *shape = NULL;
    fz_buffer *commands = NULL;
    fz_var(shape);
    fz_var(commands);
    fz_try(ctx) {
        fz_font *face = NULL;
        int gid = fz_encode_character_with_fallback(ctx, fonts->base, (int)unicode,
            0, FZ_LANG_ja, &face);
        if (!gid)
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "No OCR font covers U+%04X", unicode);
        float advance = 1000 * fz_advance_glyph(ctx, face, gid, 0);
        shape = fz_outline_glyph(ctx, face, gid, fz_scale(1000, 1000));
        if (!shape)
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "No scalable OCR outline for U+%04X", unicode);
        fz_rect bounds = fz_bound_path(ctx, shape, NULL, fz_identity);
        if (fz_is_empty_rect(bounds))
            bounds = fz_make_rect(0, 0, 0, 0);
        commands = fz_new_buffer(ctx, 512);
        fz_walk_path(ctx, shape, &walker, commands);
        if (!fz_is_empty_rect(bounds))
            fz_append_string(ctx, commands, "f\n");
        unsigned char *data = NULL;
        out->commands.length = fz_buffer_storage(ctx, commands, &data);
        out->commands.data = data;
        out->commands.owner = commands;
        out->bounds = (pcm_rect){bounds.x0, bounds.y0, bounds.x1, bounds.y1};
        out->advance = advance;
        commands = NULL;
    }
    fz_always(ctx) {
        fz_drop_buffer(ctx, commands);
        fz_drop_path(ctx, shape);
    }
    fz_catch(ctx)
        return fail(error, PCM_ERROR, fz_caught_message(ctx));
    return PCM_OK;
}

void PCM_CALL pcm_ocr_glyph_release(pcm_ocr_glyphs *fonts, pcm_ocr_glyph *glyph)
{
    if (!fonts || !glyph)
        return;
    fz_drop_buffer(fonts->ctx, glyph->commands.owner);
    memset(glyph, 0, sizeof(*glyph));
}

void PCM_CALL pcm_ocr_glyphs_drop(pcm_ocr_glyphs *fonts)
{
    if (!fonts)
        return;
    fz_drop_font(fonts->ctx, fonts->base);
    fz_drop_context(fonts->ctx);
    free(fonts);
}
