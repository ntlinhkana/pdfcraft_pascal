#ifndef PDFCRAFT_MUPDF_READER_INTERNAL_H
#define PDFCRAFT_MUPDF_READER_INTERNAL_H

#include "pcmp.h"

#include <mupdf/fitz.h>
#include <mupdf/pdf.h>

enum {
    PCM_MAX_PAGES = 100000,
    PCM_MAX_BYTES = 512 * 1024 * 1024,
    PCM_MAX_PIXELS = 32 * 1024 * 1024,
    PCM_MAX_CHARS = 2000000,
    PCM_STORE_BYTES = 64 * 1024 * 1024
};

struct pcm_doc {
    fz_context *ctx;
    pdf_document *pdf;
    int count;
    unsigned int refs;
    int has_outline, has_attachments, has_signatures;
    fz_outline *outline;
    pcm_bookmark *bookmarks;
    size_t bookmark_count;
    pdf_obj *attachments;
    pcm_signature *signatures;
    size_t signature_count;
};

struct pcm_page {
    pcm_doc *doc;
    pdf_page *pdf;
    fz_matrix pdf_to_display;
    fz_rect display;
    fz_display_list *list;
    unsigned int list_flags;
    pcm_char *characters;
    size_t char_count;
    int has_text, has_fields, has_links;
    fz_link *links;
    pcm_field *fields;
    int32_t *field_annotation_flags;
    size_t field_count;
};

static inline int fail(pcm_error *error, int status, const char *text)
{
    if (error)
        fz_strlcpy(error->message, text, sizeof(error->message));
    return status;
}

static inline void reset_error(pcm_error *error)
{
    if (error)
        error->message[0] = 0;
}

static inline pcm_rect rect_to_abi(fz_rect r)
{
    return (pcm_rect){r.x0, r.y0, r.x1, r.y1};
}

void pcm_drop_navigation(pcm_doc *doc);
void pcm_drop_page_navigation(pcm_page *page);

#endif
