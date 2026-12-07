#ifndef PDFCRAFT_MUPDF_H
#define PDFCRAFT_MUPDF_H

#include <stddef.h>
#include <stdint.h>

#ifdef _WIN32
# ifdef PCM_BUILD_DLL
#  define PCM_API __declspec(dllexport)
# else
#  define PCM_API __declspec(dllimport)
# endif
# define PCM_CALL __cdecl
#else
# define PCM_API
# define PCM_CALL
#endif

#ifdef __cplusplus
extern "C" {
#endif

#define PCM_ABI_VERSION 2u

enum pcm_status {
    PCM_OK = 0,
    PCM_INVALID = 1,
    PCM_ERROR = 2,
    PCM_PASSWORD = 3,
    PCM_CANCELLED = 4,
    PCM_RANGE = 5
};

enum pcm_render_flags {
    PCM_RENDER_ANNOTATIONS = 1u,
    PCM_RENDER_PRINT = 2u,
    PCM_RENDER_HIGHLIGHT_FIELDS = 4u
};

enum pcm_char_flags {
    PCM_CHAR_BOLD = 1u,
    PCM_CHAR_ITALIC = 2u,
    PCM_CHAR_LINE_BREAK = 4u,
    PCM_CHAR_VERTICAL = 8u,
    PCM_CHAR_RTL = 16u
};

typedef struct pcm_error { char message[512]; } pcm_error;
typedef struct pcm_doc pcm_doc;
typedef struct pcm_page pcm_page;
typedef struct pcm_rect { float left, bottom, right, top; } pcm_rect;
typedef struct pcm_matrix { float a, b, c, d, e, f; } pcm_matrix;
typedef struct pcm_tile { int32_t left, top, right, bottom; } pcm_tile;

typedef struct pcm_doc_info {
    int32_t page_count, revision, owner, repaired, form_type;
    uint32_t permissions;
} pcm_doc_info;

typedef struct pcm_page_info {
    pcm_rect crop;
    pcm_matrix pdf_to_display;
    float width, height;
    int32_t quarter_turns;
} pcm_page_info;

typedef struct pcm_char {
    uint32_t codepoint, line, flags;
    float size, origin_x, origin_y;
    pcm_rect bounds;
} pcm_char;

enum pcm_view_kind {
    PCM_VIEW_KEEP, PCM_VIEW_FIT, PCM_VIEW_WIDTH, PCM_VIEW_HEIGHT, PCM_VIEW_RECT
};

typedef struct pcm_destination {
    int32_t page, kind;
    uint32_t coordinates; /* bit 0: x present; bit 1: y present */
    float x, y, width, height, zoom;
} pcm_destination;

typedef struct pcm_bookmark {
    const char *title;
    int32_t parent;
    pcm_destination destination;
} pcm_bookmark;

typedef struct pcm_field_option {
    const char *title;
    int32_t selected;
} pcm_field_option;

typedef struct pcm_field {
    const char *name, *value, *tooltip, *export_value;
    const pcm_field_option *options;
    pcm_rect bounds;
    int32_t kind, flags, option_count;
} pcm_field;

typedef struct pcm_buffer {
    const uint8_t *data;
    size_t length;
    void *owner;
} pcm_buffer;

typedef struct pcm_signature {
    const char *subfilter, *reason, *time;
    const uint8_t *contents;
    size_t content_length;
    int32_t byte_range[16], range_count, certification;
} pcm_signature;

typedef struct pcm_redaction {
    pcm_rect box;
    int32_t page;
    uint32_t rgb;
} pcm_redaction;

typedef int (PCM_CALL *pcm_cancel_fn)(void *user);

/* Returned version string has static lifetime. All indexes start at zero. */
PCM_API uint32_t PCM_CALL pcm_abi_version(void);
PCM_API const char *PCM_CALL pcm_mupdf_version(void);

/* The caller holds immutable bytes until it drops the document and all its pages.
   Calls on one document and all its pages must be serialized by the caller.
   Separate documents may be used simultaneously on separate threads.
   A negative revision means there is no PDF security handler. */
PCM_API int PCM_CALL pcm_doc_open(const void *bytes, size_t length, const char *password,
    pcm_doc **out, pcm_doc_info *info, pcm_error *error);
PCM_API void PCM_CALL pcm_doc_drop(pcm_doc *doc);
PCM_API int PCM_CALL pcm_doc_page_info(pcm_doc *doc, int32_t index, pcm_page_info *info,
    pcm_error *error);
PCM_API int PCM_CALL pcm_page_open(pcm_doc *doc, int32_t index, pcm_page **out,
    pcm_page_info *info, pcm_error *error);
PCM_API void PCM_CALL pcm_page_drop(pcm_page *page);

/* Characters are in reading order with synthetic U+000A line separators.
   Bounds and origin are in PDF user space. The page owns the returned array. */
PCM_API int PCM_CALL pcm_page_text(pcm_page *page, const pcm_char **characters,
    size_t *count, pcm_error *error);

/* Output is tightly packed BGRA on white. Tile coordinates are relative to the
   complete raster after view rotation. A non-null cancel_event is a borrowed
   Windows event handle that must remain valid until this call returns.
   Discard output whenever the returned status differs from PCM_OK. */
PCM_API int PCM_CALL pcm_page_render(pcm_page *page, int32_t width, int32_t height,
    int32_t quarter_turns, const pcm_tile *tile, uint32_t flags, void *bgra,
    size_t length, void *cancel_event, pcm_error *error);

/* UTF-8 labels and metadata copy into the caller's buffer. On PCM_RANGE, needed
   receives the full byte count including NUL. Pass nil/0 to measure. */
PCM_API int PCM_CALL pcm_doc_label(pcm_doc *doc, int32_t index, char *text,
    size_t capacity, size_t *needed, pcm_error *error);
PCM_API int PCM_CALL pcm_doc_metadata(pcm_doc *doc, const char *key, char *text,
    size_t capacity, size_t *needed, pcm_error *error);

/* These borrowed views remain valid until their document/page is dropped. A
   missing target uses page -1. Field kinds follow the Pascal UI contract. */
PCM_API int PCM_CALL pcm_doc_bookmarks(pcm_doc *doc, const pcm_bookmark **items,
    size_t *count, pcm_error *error);
PCM_API int PCM_CALL pcm_doc_named_page(pcm_doc *doc, const char *name,
    int32_t *target, pcm_error *error);
PCM_API int PCM_CALL pcm_page_link(pcm_page *page, double x, double y,
    pcm_destination *destination, const char **uri, pcm_error *error);
PCM_API int PCM_CALL pcm_page_fields(pcm_page *page, const pcm_field **items,
    size_t *count, pcm_error *error);
/* Both arrays have count entries and remain valid until the page is dropped.
   annotation_flags contains each widget's /F flags. pcm_field.flags is /Ff. */
PCM_API int PCM_CALL pcm_page_fields_with_flags(pcm_page *page, const pcm_field **items,
    const int32_t **annotation_flags, size_t *count, pcm_error *error);
PCM_API int PCM_CALL pcm_page_fill_candidate(pcm_page *page, double x, double y,
    int32_t *found, pcm_error *error);
PCM_API int PCM_CALL pcm_doc_attachment_count(pcm_doc *doc, size_t *count, pcm_error *error);
PCM_API int PCM_CALL pcm_doc_attachment_name(pcm_doc *doc, int32_t index,
    const char **name, pcm_error *error);
PCM_API int PCM_CALL pcm_doc_attachment(pcm_doc *doc, int32_t index,
    pcm_buffer *out, pcm_error *error);
PCM_API int PCM_CALL pcm_doc_signatures(pcm_doc *doc, const pcm_signature **items,
    size_t *count, pcm_error *error);
/* Raster image samples are in source orientation and straight BGRA. */
PCM_API int PCM_CALL pcm_doc_image(pcm_doc *doc, int32_t number, int32_t generation,
    pcm_buffer *out, int32_t *width, int32_t *height, pcm_error *error);

/* Operates on a dedicated editing snapshot with no open page handles.
   A successful operation with no changes has an empty output. */
PCM_API int PCM_CALL pcm_doc_flatten(pcm_doc *doc, const int32_t *pages, size_t count,
    int32_t for_print, pcm_buffer *out, pcm_error *error);
/* Returns a full, garbage-collected copy. Areas must be sorted by page. A
   dedicated document with no open pages is required. */
PCM_API int PCM_CALL pcm_doc_redact(pcm_doc *doc, const pcm_redaction *areas, size_t count,
    pcm_cancel_fn cancel, void *user, pcm_buffer *out, pcm_error *error);

/* Release the data and clear the output before dropping the document. */
PCM_API void PCM_CALL pcm_doc_buffer_drop(pcm_doc *doc, pcm_buffer *buffer);

#ifdef __cplusplus
}
#endif

#endif
