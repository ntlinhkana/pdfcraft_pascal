#ifndef PDFCRAFT_MUPDF_OBJECTS_H
#define PDFCRAFT_MUPDF_OBJECTS_H

#include "pcmp.h"

#ifdef __cplusplus
extern "C" {
#endif

#define PCMO_ABI_VERSION 2u

typedef struct pcmo_doc pcmo_doc;
typedef uint32_t pcmo_ref;

enum pcmo_operation {
    PCMO_TRAILER = 1, PCMO_ROOT, PCMO_VERSION, PCMO_IS_ENCRYPTED, PCMO_IS_LINEARIZED,
    PCMO_PAGE_COUNT, PCMO_PAGE, PCMO_FLATTEN_INHERITANCE, PCMO_RESET_PAGE_TREE,
    PCMO_INSERT_PAGE, PCMO_DELETE_PAGE, PCMO_IMPORT, PCMO_XREF_LENGTH, PCMO_REFERENCE,
    PCMO_KIND, PCMO_OBJECT_NUMBER, PCMO_GENERATION,
    PCMO_DICT_COUNT, PCMO_DICT_KEY, PCMO_DICT_GET, PCMO_DICT_PUT, PCMO_DICT_DELETE,
    PCMO_ARRAY_COUNT, PCMO_ARRAY_GET, PCMO_ARRAY_SET, PCMO_ARRAY_ADD, PCMO_ARRAY_DELETE,
    PCMO_INTEGER, PCMO_NUMBER, PCMO_BOOL, PCMO_NAME, PCMO_STRING, PCMO_TEXT,
    PCMO_NEW_DICT, PCMO_NEW_ARRAY, PCMO_NEW_INT, PCMO_NEW_REAL, PCMO_NEW_BOOL,
    PCMO_NEW_NAME, PCMO_NEW_STRING, PCMO_NEW_TEXT, PCMO_INDIRECT, PCMO_NEW_STREAM,
    PCMO_STREAM_READ, PCMO_STREAM_REPLACE, PCMO_PAGE_CONTENT, PCMO_STREAM_DICT,
    PCMO_SERIALIZE_OBJECT, PCMO_RESET_WRITE, PCMO_SET_ENCRYPTION, PCMO_SET_OBJECT_STREAMS,
    PCMO_SET_MIN_VERSION, PCMO_WRITE, PCMO_VALIDATE, PCMO_WARNING, PCMO_CLEAR_OBJECTS,
    PCMO_TEXT_SHOW, PCMO_FONT_ENCODE, PCMO_INLINE_IMAGE_END
};

enum pcmo_kind {
    PCMO_NULL = 1u, PCMO_DICTIONARY = 2u, PCMO_ARRAY = 4u, PCMO_STRING_VALUE = 8u,
    PCMO_NAME_VALUE = 16u, PCMO_NUMBER_VALUE = 32u, PCMO_INTEGER_VALUE = 64u,
    PCMO_BOOL_VALUE = 128u, PCMO_STREAM = 256u, PCMO_REF = 512u
};

enum pcmo_encryption { PCMO_KEEP, PCMO_REMOVE, PCMO_RC4_40, PCMO_RC4_128, PCMO_AES_128, PCMO_AES_256 };
enum pcmo_validation_notice { PCMO_VALIDATED_JBIG2_FILE_HEADER = 1u };

/* Initialize this record to zero before every call. The operation selects input
   fields and fills the result fields. Page, array, and dictionary indexes are
   zero-based. Invalid/deleted object references are rejected. Strings returned
   in out_data are NUL terminated, with out_size excluding the NUL. All out_data
   buffers (including streams) are owned by the caller after PCM_OK. */
typedef struct pcmo_args {
    pcmo_ref object, value;
    int32_t index, option;
    int64_t integer;
    double number;
    const void *data;
    size_t size;
    const char *name;
    pcmo_doc *source;
    pcmo_ref result;
    uint32_t flags;
    int64_t out_integer;
    double out_number;
    void *out_data;
    size_t out_size;
} pcmo_args;

PCM_API uint32_t PCM_CALL pcmo_abi_version(void);
/* bytes=NULL and length=0 creates an empty PDF. Otherwise the caller keeps the
   original bytes immutable until close. Use each document on one thread at a
   time, including its use as a source. Object references belong to their
   document and live until it closes or PCMO_CLEAR_OBJECTS is called. */
PCM_API int PCM_CALL pcmo_open(const void *bytes, size_t length, const char *password,
    pcmo_doc **out, pcm_error *error);
PCM_API void PCM_CALL pcmo_close(pcmo_doc *doc);
PCM_API int PCM_CALL pcmo_call(pcmo_doc *doc, int32_t operation, pcmo_args *args, pcm_error *error);
PCM_API void PCM_CALL pcmo_free(void *buffer);

#ifdef __cplusplus
}
#endif

#endif
