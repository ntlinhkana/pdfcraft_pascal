#ifndef PDFCRAFT_MUPDF_OCR_GLYPH_H
#define PDFCRAFT_MUPDF_OCR_GLYPH_H

#include "pcmp.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct pcm_ocr_glyphs pcm_ocr_glyphs;

typedef struct pcm_ocr_glyph {
    pcm_rect bounds;
    float advance;
    pcm_buffer commands;
} pcm_ocr_glyph;

/* One export owns the lookup context and uses it on a single thread.
   Advance, bounds and PDF path commands use 1,000 units per em.
   Release each successfully read glyph before dropping its context. */
PCM_API int PCM_CALL pcm_ocr_glyphs_open_v1(pcm_ocr_glyphs **out, pcm_error *error);
PCM_API int PCM_CALL pcm_ocr_glyph_read(pcm_ocr_glyphs *fonts, uint32_t unicode,
    pcm_ocr_glyph *out, pcm_error *error);
PCM_API void PCM_CALL pcm_ocr_glyph_release(pcm_ocr_glyphs *fonts, pcm_ocr_glyph *glyph);
PCM_API void PCM_CALL pcm_ocr_glyphs_drop(pcm_ocr_glyphs *fonts);

#ifdef __cplusplus
}
#endif

#endif
