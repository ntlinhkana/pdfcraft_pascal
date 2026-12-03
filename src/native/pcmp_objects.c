#include "pcmp_objects.h"
#include <mupdf/fitz.h>
#include <mupdf/pdf.h>
#include <windows.h>
#include <process.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>

#define PCMO_BYTE_LIMIT ((size_t)512 * 1024 * 1024)
#define PCMO_CONTENT_LIMIT ((size_t)64 * 1024 * 1024)
#define PCMO_OBJECT_LIMIT 4000000u
#define PCMO_VALIDATE_BYTES ((size_t)2 * 1024 * 1024 * 1024)
#define PCMO_PARALLEL_MIN_BYTES ((size_t)32 * 1024 * 1024)
#define PCMO_TRAILER_REF UINT32_MAX

typedef struct pcmo_import_map {
    struct pcmo_import_map *next;
    LONG64 source_id;
    uint32_t count;
    uint32_t *objects;
} pcmo_import_map;

struct pcmo_doc {
    fz_context *ctx;
    pdf_document *pdf;
    const void *source_bytes;
    size_t source_length;
    LONG64 id;
    pdf_obj **objects;
    uint32_t used, capacity;
    pcmo_import_map *imports;
    pdf_write_options write;
    int warnings;
    int allow_jbig2_file_header, saw_jbig2_file_header;
    char last_warning[512];
};

static volatile LONG64 next_document;

static int report(pcm_error *error, int code, const char *message)
{
    if (error)
        snprintf(error->message, sizeof(error->message), "%s", message ? message : "");
    return code;
}

static void capture_warning(void *user, const char *message)
{
    pcmo_doc *doc = user;
    static const char repeated[] = "... repeated ";
    if (strncmp(message, repeated, sizeof(repeated) - 1) == 0) {
        const char *count = message + sizeof(repeated) - 1;
        size_t digits = strspn(count, "0123456789");
        if (digits && strcmp(count + digits, " times...") == 0)
            return;
    }
    if (doc->allow_jbig2_file_header && strcmp(message,
        "jbig2dec warning: JBIG2 file header ignored in supposedly embedded stream (segment 4294967295)") == 0) {
        doc->saw_jbig2_file_header = 1;
        return;
    }
    if (doc->warnings < INT_MAX)
        ++doc->warnings;
    snprintf(doc->last_warning, sizeof(doc->last_warning), "%s", message);
}

static void ignore_error(void *user, const char *message)
{
    (void)user;
    (void)message;
}

static void reset_write(pcmo_doc *doc)
{
    doc->write = pdf_default_write_options;
    doc->write.dont_regenerate_id = 1;
    doc->write.reproducible = 1;
    doc->write.do_encrypt = PDF_ENCRYPT_KEEP;
}

static void clear_objects(pcmo_doc *doc)
{
    for (uint32_t i = 0; i < doc->used; ++i)
        pdf_drop_obj(doc->ctx, doc->objects[i]);
    doc->used = 0;
}

uint32_t PCM_CALL pcmo_abi_version(void)
{
    return PCMO_ABI_VERSION;
}

int PCM_CALL pcmo_open(const void *bytes, size_t length, const char *password,
    pcmo_doc **out, pcm_error *error)
{
    if (!out || (!!bytes != !!length) || length > PCMO_BYTE_LIMIT)
        return report(error, PCM_INVALID, "Invalid PDF input buffer");
    *out = NULL;
    pcmo_doc *doc = calloc(1, sizeof(*doc));
    if (!doc)
        return report(error, PCM_ERROR, "Could not allocate a PDF object context");
    fz_context *ctx = fz_new_context(NULL, NULL, 32 * 1024 * 1024);
    if (!ctx) {
        free(doc);
        return report(error, PCM_ERROR, "Could not initialize MuPDF");
    }
    doc->ctx = ctx;
    doc->source_bytes = bytes;
    doc->source_length = length;
    doc->id = InterlockedIncrement64(&next_document);
    fz_set_warning_callback(ctx, capture_warning, doc);
    fz_set_error_callback(ctx, ignore_error, NULL);
    int status = PCM_OK;
    fz_stream *input = NULL;
    fz_var(input);
    fz_var(status);
    fz_try(ctx) {
        reset_write(doc);
        if (bytes) {
            input = fz_open_memory(ctx, bytes, length);
            doc->pdf = pdf_open_document_with_stream(ctx, input);
            if (!pdf_authenticate_password(ctx, doc->pdf, password ? password : ""))
                status = report(error, PCM_PASSWORD, "The PDF requires a correct user or owner password");
        } else {
            doc->pdf = pdf_create_document(ctx);
        }
    }
    fz_always(ctx)
        fz_drop_stream(ctx, input);
    fz_catch(ctx)
        status = report(error, PCM_ERROR, fz_caught_message(ctx));
    if (status != PCM_OK) {
        pcmo_close(doc);
        return status;
    }
    *out = doc;
    return report(error, PCM_OK, NULL);
}

void PCM_CALL pcmo_close(pcmo_doc *doc)
{
    if (!doc)
        return;
    clear_objects(doc);
    fz_free(doc->ctx, doc->objects);
    while (doc->imports) {
        pcmo_import_map *map = doc->imports;
        doc->imports = map->next;
        fz_free(doc->ctx, map->objects);
        fz_free(doc->ctx, map);
    }
    SecureZeroMemory(doc->write.opwd_utf8, sizeof(doc->write.opwd_utf8));
    SecureZeroMemory(doc->write.upwd_utf8, sizeof(doc->write.upwd_utf8));
    pdf_drop_document(doc->ctx, doc->pdf);
    fz_drop_context(doc->ctx);
    free(doc);
}

void PCM_CALL pcmo_free(void *buffer)
{
    free(buffer);
}

static pdf_obj *get_from(fz_context *ctx, pcmo_doc *doc, pcmo_ref ref)
{
    if (ref == 0)
        return PDF_NULL;
    if (ref == PCMO_TRAILER_REF)
        return pdf_trailer(ctx, doc->pdf);
    if (ref > doc->used)
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "Invalid PDF object reference");
    return doc->objects[ref - 1];
}

static pdf_obj *get(pcmo_doc *doc, pcmo_ref ref)
{
    return get_from(doc->ctx, doc, ref);
}

static void expect_room(pcmo_doc *doc)
{
    if (doc->used < doc->capacity)
        return;
    if (doc->used == PCMO_OBJECT_LIMIT)
        fz_throw(doc->ctx, FZ_ERROR_LIMIT, "Too many retained PDF object references");
    uint32_t cap = doc->capacity ? doc->capacity * 2 : 256;
    if (cap > PCMO_OBJECT_LIMIT)
        cap = PCMO_OBJECT_LIMIT;
    doc->objects = fz_realloc_array(doc->ctx, doc->objects, cap, pdf_obj *);
    doc->capacity = cap;
}

static pcmo_ref retain(pcmo_doc *doc, pdf_obj *object)
{
    if (!object || object == PDF_NULL)
        return 0;
    expect_room(doc);
    doc->objects[doc->used++] = pdf_keep_obj(doc->ctx, object);
    return doc->used;
}

static pcmo_ref own(pcmo_doc *doc, pdf_obj *object)
{
    pcmo_ref ref = 0;
    fz_var(ref);
    fz_try(doc->ctx)
        ref = retain(doc, object);
    fz_always(doc->ctx)
        pdf_drop_obj(doc->ctx, object);
    fz_catch(doc->ctx)
        fz_rethrow(doc->ctx);
    return ref;
}

static const char *name_arg(fz_context *ctx, const char *name)
{
    if (!name)
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "A PDF name is required");
    return *name == '/' ? name + 1 : name;
}

static void bytes_out(fz_context *ctx, pcmo_args *args, const void *data, size_t size, size_t limit)
{
    if (size > limit)
        fz_throw(ctx, FZ_ERROR_LIMIT, "PDF output exceeds the size limit");
    void *buffer = malloc(size + 1);
    if (!buffer)
        fz_throw(ctx, FZ_ERROR_SYSTEM, "Could not allocate PDF output");
    if (size)
        memcpy(buffer, data, size);
    ((unsigned char *)buffer)[size] = 0;
    args->out_data = buffer;
    args->out_size = size;
}

static void prefixed_name_out(fz_context *ctx, pcmo_args *args, const char *name)
{
    size_t len = strlen(name);
    if (len > 4096)
        fz_throw(ctx, FZ_ERROR_LIMIT, "PDF name exceeds the size limit");
    char string[4098];
    string[0] = '/';
    memcpy(string + 1, name, len);
    bytes_out(ctx, args, string, len + 1, sizeof(string));
}

static unsigned kind(fz_context *ctx, pdf_obj *obj)
{
    unsigned value = pdf_is_indirect(ctx, obj) ? PCMO_REF : 0;
    if (pdf_is_stream(ctx, obj))
        return value | PCMO_STREAM;
    if (pdf_is_dict(ctx, obj))
        return value | PCMO_DICTIONARY;
    if (pdf_is_array(ctx, obj))
        return value | PCMO_ARRAY;
    if (pdf_is_string(ctx, obj))
        return value | PCMO_STRING_VALUE;
    if (pdf_is_name(ctx, obj))
        return value | PCMO_NAME_VALUE;
    if (pdf_is_int(ctx, obj))
        return value | PCMO_INTEGER_VALUE | PCMO_NUMBER_VALUE;
    if (pdf_is_real(ctx, obj))
        return value | PCMO_NUMBER_VALUE;
    if (pdf_is_bool(ctx, obj))
        return value | PCMO_BOOL_VALUE;
    return value | PCMO_NULL;
}

static pcmo_import_map *import_map(pcmo_doc *doc, pcmo_doc *source)
{
    fz_context *ctx = doc->ctx;
    pcmo_import_map *map = doc->imports;
    while (map && map->source_id != source->id)
        map = map->next;
    if (!map) {
        map = fz_malloc_struct(ctx, pcmo_import_map);
        map->source_id = source->id;
        map->next = doc->imports;
        doc->imports = map;
    }
    int count = pdf_xref_len(ctx, source->pdf);
    if (count < 1 || count > (int)PCMO_OBJECT_LIMIT)
        fz_throw(ctx, FZ_ERROR_LIMIT, "Source PDF cross-reference table exceeds the import limit");
    if ((uint32_t)count > map->count) {
        map->objects = fz_realloc_array(ctx, map->objects, count, uint32_t);
        memset(map->objects + map->count, 0, ((uint32_t)count - map->count) * sizeof(uint32_t));
        map->count = (uint32_t)count;
    }
    return map;
}

static pdf_obj *import_value(pcmo_doc *dest, pcmo_import_map *map, pdf_obj *object,
    int depth, int *budget)
{
    fz_context *ctx = dest->ctx;
    if (depth > 128 || --*budget < 0)
        fz_throw(ctx, FZ_ERROR_LIMIT, "PDF object graph exceeds the import limit");
    if (pdf_is_indirect(ctx, object)) {
        int num = pdf_to_num(ctx, object);
        if (num < 1 || (uint32_t)num >= map->count)
            return PDF_NULL;
        if (map->objects[num])
            return pdf_new_indirect(ctx, dest->pdf, map->objects[num], 0);
        pdf_obj *resolved = pdf_resolve_indirect(ctx, object);
        pdf_obj *type = pdf_dict_get(ctx, resolved, PDF_NAME(Type));
        if (pdf_name_eq(ctx, type, PDF_NAME(Pages)))
            return PDF_NULL;
        int next = pdf_create_object(ctx, dest->pdf);
        map->objects[num] = next;
        pdf_obj *value = NULL;
        pdf_obj *ref = NULL;
        fz_buffer *stream = NULL;
        fz_var(value);
        fz_var(ref);
        fz_var(stream);
        fz_try(ctx) {
            ref = pdf_new_indirect(ctx, dest->pdf, next, 0);
            /* An annotation can refer to a page whose contents have not been
               imported yet. Reserve its identity without following its page tree. */
            if (pdf_name_eq(ctx, type, PDF_NAME(Page))) {
                value = pdf_new_dict(ctx, dest->pdf, 1);
                pdf_dict_put(ctx, value, PDF_NAME(Type), PDF_NAME(Page));
            } else {
                value = import_value(dest, map, resolved, depth + 1, budget);
            }
            pdf_update_object(ctx, dest->pdf, next, value);
            if (pdf_is_stream(ctx, object)) {
                stream = pdf_load_raw_stream(ctx, object);
                pdf_update_stream(ctx, dest->pdf, ref, stream, 1);
            }
        }
        fz_always(ctx) {
            pdf_drop_obj(ctx, value);
            fz_drop_buffer(ctx, stream);
        }
        fz_catch(ctx) {
            pdf_drop_obj(ctx, ref);
            fz_rethrow(ctx);
        }
        return ref;
    }
    if (!pdf_is_dict(ctx, object) && !pdf_is_array(ctx, object))
        return pdf_keep_obj(ctx, object);
    int dict = pdf_is_dict(ctx, object);
    int count = dict ? pdf_dict_len(ctx, object) : pdf_array_len(ctx, object);
    pdf_obj *copy = dict ? pdf_new_dict(ctx, dest->pdf, count) : pdf_new_array(ctx, dest->pdf, count);
    fz_var(count);
    fz_try(ctx) {
        for (int i = 0; i < count; ++i) {
            if (dict) {
                pdf_obj *key = pdf_dict_get_key(ctx, object, i);
                pdf_obj *item = pdf_dict_get_val(ctx, object, i);
                pdf_dict_put_drop(ctx, copy, key, import_value(dest, map, item, depth + 1, budget));
            } else {
                pdf_obj *item = pdf_array_get(ctx, object, i);
                pdf_array_push_drop(ctx, copy, import_value(dest, map, item, depth + 1, budget));
            }
        }
    }
    fz_catch(ctx) {
        pdf_drop_obj(ctx, copy);
        fz_rethrow(ctx);
    }
    return copy;
}

static void insert_page(pcmo_doc *doc, pcmo_doc *source, pdf_obj *object, int index)
{
    fz_context *ctx = doc->ctx;
    if (source == doc) {
        pdf_insert_page(ctx, doc->pdf, index, object);
        return;
    }
    pcmo_import_map *map = import_map(doc, source);
    int budget = (int)PCMO_OBJECT_LIMIT;
    pdf_obj *ref = NULL;
    pdf_obj *page = NULL;
    fz_var(ref);
    fz_var(page);
    fz_try(ctx) {
        ref = import_value(doc, map, object, 0, &budget);
        int number = pdf_to_num(ctx, ref);
        if (number < 1)
            fz_throw(ctx, FZ_ERROR_FORMAT, "The source page has no reference");
        page = pdf_new_dict(ctx, doc->pdf, 16);
        for (int i = 0; i < pdf_dict_len(ctx, object); ++i) {
            pdf_obj *key = pdf_dict_get_key(ctx, object, i);
            if (pdf_name_eq(ctx, key, PDF_NAME(Parent)))
                continue;
            pdf_dict_put_drop(ctx, page, key,
                import_value(doc, map, pdf_dict_get_val(ctx, object, i), 0, &budget));
        }
        pdf_obj *inherited[] = { PDF_NAME(Resources), PDF_NAME(MediaBox), PDF_NAME(CropBox), PDF_NAME(Rotate) };
        for (size_t i = 0; i < sizeof(inherited) / sizeof(*inherited); ++i) {
            pdf_obj *key = inherited[i];
            pdf_obj *value = pdf_dict_get_inheritable(ctx, object, key);
            if (value && !pdf_dict_get(ctx, page, key))
                pdf_dict_put_drop(ctx, page, key, import_value(doc, map, value, 0, &budget));
        }
        pdf_update_object(ctx, doc->pdf, number, page);
        pdf_insert_page(ctx, doc->pdf, index, ref);
    }
    fz_always(ctx) {
        pdf_drop_obj(ctx, page);
        pdf_drop_obj(ctx, ref);
    }
    fz_catch(ctx)
        fz_rethrow(ctx);
}

enum {
    VALIDATION_WORKERS = 16,
    VALIDATION_BASE_WORKERS = 8,
    VALIDATION_RANGE = 16
};

typedef struct pcmo_stream_checks {
    volatile LONG cursor;
    volatile LONG stopped;
    volatile LONG jbig2_file_header;
    volatile LONG64 bytes;
    int objects;
} pcmo_stream_checks;

typedef struct pcmo_stream_worker {
    pcmo_stream_checks *checks;
    const void *bytes;
    size_t length;
    pcm_error error;
} pcmo_stream_worker;

static int finished_checking(pcmo_stream_checks *checks)
{
    return InterlockedCompareExchange(&checks->stopped, 0, 0) != 0;
}

static size_t drain_stream(fz_context *ctx, fz_stream *stream, pcmo_stream_checks *checks)
{
    unsigned char block[16384];
    size_t n, total = 0;
    while (!finished_checking(checks) && (n = fz_read(ctx, stream, block, sizeof(block))) != 0) {
        if (InterlockedAdd64(&checks->bytes, (LONG64)n) > (LONG64)PCMO_VALIDATE_BYTES)
            fz_throw(ctx, FZ_ERROR_LIMIT, "Decoded PDF streams exceed the validation limit");
        total += n;
    }
    if (stream->error)
        fz_throw(ctx, FZ_ERROR_FORMAT, "A PDF stream could not be decoded");
    return total;
}

static size_t jbig2_image_size(pcmo_doc *doc, int number)
{
    fz_context *ctx = doc->ctx;
    pdf_obj *stream = pdf_cache_object(ctx, doc->pdf, number)->obj;
    if (!pdf_name_eq(ctx, pdf_dict_geta(ctx, stream, PDF_NAME(Filter), PDF_NAME(F)), PDF_NAME(JBIG2Decode)) ||
        !pdf_name_eq(ctx, pdf_dict_get(ctx, stream, PDF_NAME(Subtype)), PDF_NAME(Image)) ||
        !pdf_is_null(ctx, pdf_dict_geta(ctx, stream, PDF_NAME(DecodeParms), PDF_NAME(DP))) ||
        pdf_dict_get_int(ctx, stream, PDF_NAME(BitsPerComponent)) != 1)
        return 0;

    int width = pdf_dict_get_int(ctx, stream, PDF_NAME(Width));
    int height = pdf_dict_get_int(ctx, stream, PDF_NAME(Height));
    if (width < 1 || height < 1)
        return 0;
    return (((size_t)width + 7) / 8) * height;
}

static void check_stream_ranges(pcmo_doc *doc, pcmo_stream_checks *checks, pcm_error *error)
{
    fz_context *ctx = doc->ctx;
    fz_stream *input = NULL;
    fz_var(input);
    fz_try(ctx) {
        if (pdf_xref_len(ctx, doc->pdf) != checks->objects)
            fz_throw(ctx, FZ_ERROR_FORMAT, "PDF readback found different object counts");
        while (!finished_checking(checks)) {
            LONG first = InterlockedExchangeAdd(&checks->cursor, VALIDATION_RANGE);
            if (first >= checks->objects)
                break;
            for (int i = first; i < checks->objects && i - first < VALIDATION_RANGE; ++i) {
                if (finished_checking(checks))
                    break;
                if (!pdf_obj_num_is_stream(ctx, doc->pdf, i))
                    continue;
                size_t jbig2_size = jbig2_image_size(doc, i);
                doc->allow_jbig2_file_header = jbig2_size != 0;
                doc->saw_jbig2_file_header = 0;
                input = pdf_open_stream_number(ctx, doc->pdf, i);
                size_t length = drain_stream(ctx, input, checks);
                fz_drop_stream(ctx, input);
                input = NULL;
                doc->allow_jbig2_file_header = 0;
                if (doc->saw_jbig2_file_header && !finished_checking(checks)) {
                    if (length != jbig2_size)
                        fz_throw(ctx, FZ_ERROR_FORMAT, "A JBIG2 image does not match its declared size");
                    InterlockedExchange(&checks->jbig2_file_header, 1);
                }
            }
        }
        fz_flush_warnings(ctx);
        if (doc->warnings)
            fz_throw(ctx, FZ_ERROR_FORMAT, "%s", doc->last_warning);
    }
    fz_always(ctx) {
        doc->allow_jbig2_file_header = 0;
        fz_drop_stream(ctx, input);
    }
    fz_catch(ctx) {
        report(error, PCM_ERROR, fz_caught_message(ctx));
        fz_ignore_error(ctx);
        InterlockedExchange(&checks->stopped, 1);
    }
}

static unsigned __stdcall run_stream_worker(void *argument)
{
    pcmo_stream_worker *worker = argument;
    pcmo_doc *doc = NULL;
    SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL);
    if (pcmo_open(worker->bytes, worker->length, NULL, &doc, &worker->error) == PCM_OK) {
        check_stream_ranges(doc, worker->checks, &worker->error);
        pcmo_close(doc);
    } else {
        InterlockedExchange(&worker->checks->stopped, 1);
    }
    return 0;
}

static unsigned stream_worker_ceiling(pcmo_doc *doc, int len)
{
    fz_context *ctx = doc->ctx;
    if (doc->source_length < PCMO_PARALLEL_MIN_BYTES || doc->pdf->crypt ||
        pdf_has_unsaved_changes(ctx, doc->pdf) || len <= VALIDATION_RANGE + 1)
        return 0;

    unsigned ceiling = VALIDATION_WORKERS;
    /* Keep memory-intensive and parametrized filters on the serial path. */
    for (int i = 1; i < len; ++i) {
        if (!pdf_obj_num_is_stream(ctx, doc->pdf, i))
            continue;
        pdf_obj *stream = pdf_cache_object(ctx, doc->pdf, i)->obj;
        pdf_obj *filter = pdf_dict_geta(ctx, stream, PDF_NAME(Filter), PDF_NAME(F));
        if (pdf_dict_geta(ctx, stream, PDF_NAME(DecodeParms), PDF_NAME(DP)))
            return 0;
        if (!filter || pdf_name_eq(ctx, filter, PDF_NAME(FlateDecode)) ||
            pdf_name_eq(ctx, filter, PDF_NAME(Fl)))
            continue;
        if (!pdf_name_eq(ctx, filter, PDF_NAME(DCTDecode)) && !pdf_name_eq(ctx, filter, PDF_NAME(DCT)))
            return 0;
        int w = pdf_dict_get_int(ctx, stream, PDF_NAME(Width));
        int h = pdf_dict_get_int(ctx, stream, PDF_NAME(Height));
        int64_t pixels = (int64_t)w * h;
        if (w < 1 || h < 1 || pixels > 16000000)
            return 0;
        /* Keep the existing worker limit for larger JPEG allocations. */
        if (pixels > 8000000)
            ceiling = VALIDATION_BASE_WORKERS;
    }
    return ceiling;
}

static int validate_streams(pcmo_doc *doc)
{
    fz_context *ctx = doc->ctx;
    pcmo_stream_checks checks = { .cursor = 1, .objects = pdf_xref_len(ctx, doc->pdf) };
    pcmo_stream_worker workers[VALIDATION_WORKERS - 1] = {0};
    HANDLE threads[VALIDATION_WORKERS - 1];
    pcm_error primary_error = {0};
    int children = 0;

    /* Each worker owns a context and reads the same immutable source bytes. */
    unsigned ceiling = stream_worker_ceiling(doc, checks.objects);
    if (ceiling > 0) {
        SYSTEM_INFO system;
        MEMORYSTATUSEX memory = { .dwLength = sizeof(memory) };
        GetSystemInfo(&system);
        unsigned limit = system.dwNumberOfProcessors / 2;
        if (ceiling == VALIDATION_WORKERS && GlobalMemoryStatusEx(&memory) &&
            memory.ullAvailPhys >= (1ull << 30))
            limit = system.dwNumberOfProcessors;
        else
            ceiling = VALIDATION_BASE_WORKERS;
        unsigned ranges = ((unsigned)checks.objects - 1 + VALIDATION_RANGE - 1) / VALIDATION_RANGE;
        for (unsigned i = 1; i < ceiling && i < limit && i < ranges; ++i) {
            pcmo_stream_worker *worker = &workers[children];
            worker->bytes = doc->source_bytes;
            worker->length = doc->source_length;
            worker->checks = &checks;
            uintptr_t handle = _beginthreadex(NULL, 0, run_stream_worker, worker, 0, NULL);
            if (!handle)
                break;
            threads[children++] = (HANDLE)handle;
        }
    }
    check_stream_ranges(doc, &checks, &primary_error);
    for (int i = 0; i < children; ++i) {
        WaitForSingleObject(threads[i], INFINITE);
        CloseHandle(threads[i]);
    }
    if (primary_error.message[0])
        fz_throw(ctx, FZ_ERROR_FORMAT, "%s", primary_error.message);
    for (int i = 0; i < children; ++i)
        if (workers[i].error.message[0])
            fz_throw(ctx, FZ_ERROR_FORMAT, "%s", workers[i].error.message);
    return checks.jbig2_file_header != 0;
}

static int64_t count_page_leaves(fz_context *ctx, pdf_obj *node, pdf_mark_bits *seen,
    size_t *visited, unsigned depth)
{
    if (++*visited > PCMO_OBJECT_LIMIT || depth > 256)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The PDF page tree exceeds the validation limit");
    if (!pdf_is_dict(ctx, node))
        fz_throw(ctx, FZ_ERROR_FORMAT, "The PDF page tree contains an invalid object");
    if (pdf_mark_bits_set(ctx, seen, node))
        fz_throw(ctx, FZ_ERROR_FORMAT, "The PDF page tree contains a cycle or a repeated page reference");

    pdf_obj *type = pdf_dict_get(ctx, node, PDF_NAME(Type));
    if (pdf_name_eq(ctx, type, PDF_NAME(Page)))
        return 1;
    pdf_obj *kids = pdf_dict_get(ctx, node, PDF_NAME(Kids));
    if (!type && !kids)
        return 1;
    if (!pdf_is_array(ctx, kids))
        fz_throw(ctx, FZ_ERROR_FORMAT, "A PDF page-tree branch has no Kids array");
    int64_t count = 0;
    for (int i = 0, n = pdf_array_len(ctx, kids); i < n; ++i)
        count += count_page_leaves(ctx, pdf_array_get(ctx, kids, i), seen, visited, depth + 1);
    return count;
}

static void validate_page_tree(fz_context *ctx, pdf_document *doc)
{
    pdf_mark_bits *seen = pdf_new_mark_bits(ctx, doc);
    fz_try(ctx) {
        size_t visited = 0;
        pdf_obj *root = pdf_dict_getp(ctx, pdf_trailer(ctx, doc), "Root/Pages");
        int64_t pages = count_page_leaves(ctx, root, seen, &visited, 0);
        if (pages < 1 || pages != pdf_count_pages(ctx, doc))
            fz_throw(ctx, FZ_ERROR_FORMAT, "The PDF page tree does not match the stated page count");
    }
    fz_always(ctx)
        pdf_drop_mark_bits(ctx, seen);
    fz_catch(ctx)
        fz_rethrow(ctx);
}

static void validate_document(pcmo_doc *doc, int strict, pcmo_args *args)
{
    fz_context *ctx = doc->ctx;
    if (pdf_check_document(ctx, doc->pdf) || (strict && pdf_was_repaired(ctx, doc->pdf)))
        fz_throw(ctx, FZ_ERROR_FORMAT, "The PDF required structural repair during validation");
    if (strict >= 2) {
        validate_page_tree(ctx, doc->pdf);
        if (validate_streams(doc))
            args->flags = PCMO_VALIDATED_JBIG2_FILE_HEADER;
    }
    fz_flush_warnings(ctx);
    args->out_integer = doc->warnings;
    if (strict && doc->warnings)
        fz_throw(ctx, FZ_ERROR_FORMAT, "%s", doc->last_warning);
}

static void read_stream(pcmo_doc *doc, pdf_obj *obj, int mode, pcmo_args *args)
{
    fz_context *ctx = doc->ctx;
    fz_stream *stream = NULL;
    fz_buffer *buffer = NULL;
    size_t limit = args->size ? args->size : PCMO_CONTENT_LIMIT;
    unsigned char block[16384], *data;
    fz_var(stream);
    fz_var(buffer);
    fz_var(limit);
    if (limit > PCMO_BYTE_LIMIT)
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "Invalid PDF stream byte limit");
    fz_try(ctx) {
        if (mode == PCMO_PAGE_CONTENT)
            stream = pdf_open_contents_stream(ctx, doc->pdf, pdf_dict_get(ctx, obj, PDF_NAME(Contents)));
        else if (args->option)
            stream = pdf_open_stream(ctx, obj);
        else {
            int num = pdf_to_num(ctx, obj);
            pdf_xref_entry *entry = pdf_cache_object(ctx, doc->pdf, num);
            if (entry->stm_buf)
                stream = fz_open_buffer(ctx, entry->stm_buf);
            else
                stream = pdf_open_raw_stream(ctx, obj);
        }
        buffer = fz_new_buffer(ctx, 4096);
        size_t total = 0;
        if (stream) {
            size_t n;
            while ((n = fz_read(ctx, stream, block, sizeof(block))) != 0) {
                if (n > limit - total)
                    fz_throw(ctx, FZ_ERROR_LIMIT, "PDF stream exceeds the size limit");
                fz_append_data(ctx, buffer, block, n);
                total += n;
            }
            if (stream->error)
                fz_throw(ctx, FZ_ERROR_FORMAT, "The PDF stream could not be decoded");
        }
        fz_buffer_storage(ctx, buffer, &data);
        bytes_out(ctx, args, data, total, limit);
    }
    fz_always(ctx) {
        fz_drop_buffer(ctx, buffer);
        fz_drop_stream(ctx, stream);
    }
    fz_catch(ctx)
        fz_rethrow(ctx);
}

static size_t inline_image_sample_bytes(fz_context *ctx, pdf_obj *dict, pdf_obj *resources)
{
    int width = pdf_to_int(ctx, pdf_dict_geta(ctx, dict, PDF_NAME(Width), PDF_NAME(W)));
    int height = pdf_to_int(ctx, pdf_dict_geta(ctx, dict, PDF_NAME(Height), PDF_NAME(H)));
    int depth = pdf_to_int(ctx, pdf_dict_geta(ctx, dict, PDF_NAME(BitsPerComponent), PDF_NAME(BPC)));
    int components = 1;
    if (pdf_to_bool(ctx, pdf_dict_geta(ctx, dict, PDF_NAME(ImageMask), PDF_NAME(IM)))) {
        depth = 1;
    } else {
        pdf_obj *space = pdf_dict_geta(ctx, dict, PDF_NAME(ColorSpace), PDF_NAME(CS));
        if (pdf_is_name(ctx, space)) {
            pdf_resource_stack stack = { .resources = resources };
            pdf_obj *named = pdf_lookup_resource(ctx, &stack, PDF_NAME(ColorSpace), pdf_to_name(ctx, space));
            if (named)
                space = named;
        }
        if (space) {
            fz_colorspace *color = pdf_load_colorspace(ctx, space);
            components = fz_colorspace_n(ctx, color);
            fz_drop_colorspace(ctx, color);
        }
        if (depth == 0)
            depth = 8;
    }
    if (width < 1 || height < 1 || depth < 1 || depth > 16 || components < 1 || components > FZ_MAX_COLORS)
        fz_throw(ctx, FZ_ERROR_FORMAT, "Invalid inline image dimensions or color space");
    size_t row_bytes = ((size_t)width * components * depth + 7) / 8;
    if ((size_t)height > PCMO_CONTENT_LIMIT / row_bytes)
        fz_throw(ctx, FZ_ERROR_LIMIT, "The inline image exceeds the page editing limit");
    return row_bytes * height;
}

static int64_t inline_image_end(pcmo_doc *doc, pdf_obj *page, const unsigned char *data, size_t size)
{
    fz_context *ctx = doc->ctx;
    fz_stream *content = NULL, *samples = NULL;
    pdf_obj *dict = NULL;
    int64_t end = 0;
    pdf_lexbuf lex;
    if (!data || size > PCMO_CONTENT_LIMIT)
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "Invalid inline image input");
    pdf_lexbuf_init(ctx, &lex, PDF_LEXBUF_SMALL);
    fz_var(lex);
    fz_var(content);
    fz_var(samples);
    fz_var(dict);
    fz_var(end);
    fz_try(ctx) {
        content = fz_open_memory(ctx, data, size);
        dict = pdf_parse_dict(ctx, doc->pdf, content, &lex);
        int64_t after_id = fz_tell(ctx, content);
        unsigned char separator;
        if (after_id < 2 || (uint64_t)after_id > size || memcmp(data + after_id - 2, "ID", 2) != 0 ||
            !fz_read(ctx, content, &separator, 1) ||
            (separator != 0 && separator != '\t' && separator != '\n' && separator != '\f' &&
                separator != '\r' && separator != ' '))
            fz_throw(ctx, FZ_ERROR_FORMAT, "The inline image is missing its data delimiter");
        if (separator == '\r' && fz_read(ctx, content, &separator, 1) && separator != '\n')
            fz_seek(ctx, content, -1, SEEK_CUR);
        if (pdf_is_jpx_image(ctx, dict))
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "Inline JPEG 2000 is not supported");

        pdf_obj *resources = pdf_dict_get_inheritable(ctx, page, PDF_NAME(Resources));
        size_t remaining = inline_image_sample_bytes(ctx, dict, resources);
        samples = pdf_open_inline_stream(ctx, doc->pdf, dict, remaining, content, NULL);
        unsigned char buffer[16384];
        while (remaining) {
            size_t n = fz_read(ctx, samples, buffer, remaining < sizeof(buffer) ? remaining : sizeof(buffer));
            if (n == 0)
                fz_throw(ctx, FZ_ERROR_FORMAT, "The inline image sample data is truncated");
            remaining -= n;
        }
        if (fz_read(ctx, samples, buffer, 1) || samples->error)
            fz_throw(ctx, FZ_ERROR_FORMAT, "The inline image does not match its declared size");
        fz_drop_stream(ctx, samples);
        samples = NULL;
        /* Read the next token only after the payload has been consumed. An EI
           byte sequence inside a raw or compressed image is not a delimiter. */
        if (pdf_lex(ctx, content, &lex) != PDF_TOK_KEYWORD || strcmp(lex.scratch, "EI") != 0)
            fz_throw(ctx, FZ_ERROR_FORMAT, "The inline image does not end with EI");
        end = fz_tell(ctx, content);
    }
    fz_always(ctx) {
        fz_drop_stream(ctx, samples);
        fz_drop_stream(ctx, content);
        pdf_drop_obj(ctx, dict);
        pdf_lexbuf_fin(ctx, &lex);
    }
    fz_catch(ctx)
        fz_rethrow(ctx);
    return end;
}

static void write_pdf(pcmo_doc *doc, pcmo_args *args)
{
    fz_context *ctx = doc->ctx;
    pdf_write_options options = doc->write;
    if (args->option && (!pdf_can_be_saved_incrementally(ctx, doc->pdf) ||
        doc->pdf->has_linearization_object || options.do_encrypt != PDF_ENCRYPT_KEEP))
        fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This PDF requires a full rewrite");
    options.do_incremental = args->option != 0;
    options.do_use_objstms = options.do_incremental ? 0 : options.do_use_objstms;
    options.do_garbage = options.do_incremental ? 0 : args->index;
    fz_buffer *buffer = NULL;
    fz_output *output = NULL;
    fz_var(buffer);
    fz_var(output);
    fz_try(ctx) {
        buffer = fz_new_buffer(ctx, 65536);
        output = fz_new_output_with_buffer(ctx, buffer);
        pdf_write_document(ctx, doc->pdf, output, &options);
        fz_close_output(ctx, output);
        unsigned char *data;
        size_t length = fz_buffer_storage(ctx, buffer, &data);
        bytes_out(ctx, args, data, length, PCMO_BYTE_LIMIT);
    }
    fz_always(ctx) {
        fz_drop_output(ctx, output);
        fz_drop_buffer(ctx, buffer);
        SecureZeroMemory(options.opwd_utf8, sizeof(options.opwd_utf8));
        SecureZeroMemory(options.upwd_utf8, sizeof(options.upwd_utf8));
    }
    fz_catch(ctx)
        fz_rethrow(ctx);
}

static void set_encryption(pcmo_doc *doc, const pcmo_args *args)
{
    static const int methods[] = { PDF_ENCRYPT_KEEP, PDF_ENCRYPT_NONE, PDF_ENCRYPT_RC4_40,
        PDF_ENCRYPT_RC4_128, PDF_ENCRYPT_AES_128, PDF_ENCRYPT_AES_256 };
    if (args->option < 0 || (size_t)args->option >= sizeof(methods) / sizeof(*methods))
        fz_throw(doc->ctx, FZ_ERROR_ARGUMENT, "Unknown PDF encryption algorithm");
    const char *user = args->data ? args->data : "";
    const char *owner = args->name ? args->name : "";
    if (strlen(user) >= sizeof(doc->write.upwd_utf8) || strlen(owner) >= sizeof(doc->write.opwd_utf8))
        fz_throw(doc->ctx, FZ_ERROR_ARGUMENT, "The PDF password exceeds the encryption limit");
    doc->write.do_encrypt = methods[args->option];
    doc->write.permissions = (int)args->integer;
    memset(doc->write.upwd_utf8, 0, sizeof(doc->write.upwd_utf8));
    memset(doc->write.opwd_utf8, 0, sizeof(doc->write.opwd_utf8));
    strcpy(doc->write.upwd_utf8, user);
    strcpy(doc->write.opwd_utf8, owner);
}

static int unicode_for_cid(pdf_font_desc *font, int cid, int *runes)
{
    int count = font->to_unicode ? pdf_lookup_cmap_full(font->to_unicode, cid, runes) : 0;
    if (count == 1 && runes[0] >= 8 && runes[0] <= 13)
        runes[0] = ' ';
    if (count == 1 && (runes[0] < 32 || (runes[0] >= 127 && runes[0] < 160)))
        count = 0;
    if (!count && (size_t)cid < font->cid_to_ucs_len) {
        runes[0] = font->cid_to_ucs[cid];
        count = runes[0] != 0;
    }
    return count;
}

static void decode_font_bytes(fz_context *ctx, pdf_font_desc *font, fz_buffer *out,
    unsigned char *p, size_t length, pcmo_args *args)
{
    unsigned char *end = p + length;
    while (p < end) {
        unsigned code;
        int count = pdf_decode_cmap(font->encoding, p, end, &code);
        int cid = pdf_lookup_cmap(font->encoding, code);
        if (count < 1 || count > end - p || cid < 0)
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "The source font encoding cannot decode this text");
        int runes[PDF_MRANGE_CAP];
        int unicode_count = unicode_for_cid(font, cid, runes);
        if (unicode_count == 0)
            fz_append_rune(ctx, out, FZ_REPLACEMENT_CHARACTER);
        else
            for (int i = 0; i < unicode_count; ++i)
                fz_append_rune(ctx, out, runes[i]);
        args->out_number += pdf_lookup_hmtx(ctx, font, cid).w;
        ++args->out_integer;
        if (code == 32 && count == 1)
            ++args->flags;
        p += count;
    }
}

typedef struct {
    int rune;
    unsigned code;
    int length, cid;
} pcmo_font_code;

static int cmp_font_codes(const void *pa, const void *pb)
{
    const pcmo_font_code *a = pa, *b = pb;
    if (a->rune != b->rune)
        return a->rune < b->rune ? -1 : 1;
    if (a->length != b->length)
        return a->length - b->length;
    return (a->code > b->code) - (a->code < b->code);
}

static int cmp_font_rune(const void *p, const void *entry)
{
    int a = *(const int *)p, b = ((const pcmo_font_code *)entry)->rune;
    return (a > b) - (a < b);
}

static void encode_font_bytes(fz_context *ctx, pdf_font_desc *font, fz_buffer *out,
    const char *p, size_t length, pcmo_args *args)
{
    pdf_cmap *encoding = font->encoding;
    size_t capacity = 0, count = 0;
    for (int i = 0; i < encoding->codespace_len; ++i) {
        uint64_t range = (uint64_t)encoding->codespace[i].high - encoding->codespace[i].low + 1;
        if (range > 131072 - capacity)
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "The source font uses an encoding too large for text replacement");
        capacity += (size_t)range;
    }
    pcmo_font_code *codes = fz_malloc_array(ctx, capacity, pcmo_font_code);
    fz_var(p);
    fz_var(length);
    fz_try(ctx) {
        for (int i = 0; i < encoding->codespace_len; ++i) {
            int bytes = encoding->codespace[i].n;
            if (bytes < 1 || bytes > 4)
                continue;
            for (uint64_t code = encoding->codespace[i].low; code <= encoding->codespace[i].high; ++code) {
                int cid = pdf_lookup_cmap(encoding, (unsigned)code);
                int runes[PDF_MRANGE_CAP];
                if (cid < 0 || unicode_for_cid(font, cid, runes) != 1)
                    continue;
                if (pdf_font_cid_to_gid(ctx, font, cid) <= 0)
                    continue;
                codes[count++] = (pcmo_font_code){ runes[0], (unsigned)code, bytes, cid };
            }
        }
        qsort(codes, count, sizeof(*codes), cmp_font_codes);
        while (length) {
            int rune;
            int bytes = fz_chartorunen(&rune, p, length);
            const pcmo_font_code *entry = bsearch(&rune, codes, count, sizeof(*codes), cmp_font_rune);
            if (bytes < 1 || !entry)
                fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "The source font cannot encode U+%04X", rune);
            while (entry > codes && (entry - 1)->rune == rune)
                --entry;
            for (int i = entry->length - 1; i >= 0; --i)
                fz_append_byte(ctx, out, (entry->code >> (i * 8)) & 255);
            args->out_number += pdf_lookup_hmtx(ctx, font, entry->cid).w;
            ++args->out_integer;
            if (entry->code == 32 && entry->length == 1)
                ++args->flags;
            length -= (size_t)bytes;
            p += bytes;
        }
    }
    fz_always(ctx)
        fz_free(ctx, codes);
    fz_catch(ctx)
        fz_rethrow(ctx);
}

static void decode_text_show(fz_context *ctx, pdf_font_desc *font, fz_buffer *out, pcmo_args *args)
{
    fz_stream *stream = NULL;
    pdf_lexbuf lex;
    pdf_lexbuf_init(ctx, &lex, PDF_LEXBUF_SMALL);
    fz_var(lex);
    fz_var(stream);
    fz_try(ctx) {
        stream = fz_open_memory(ctx, args->data, args->size);
        int in_array = 0, seen_string = 0;
        for (;;) {
            pdf_token token = pdf_lex(ctx, stream, &lex);
            if (token == PDF_TOK_EOF)
                break;
            if (token == PDF_TOK_OPEN_ARRAY) {
                if (in_array)
                    fz_throw(ctx, FZ_ERROR_SYNTAX, "Invalid PDF text array");
                in_array = 1;
            } else if (token == PDF_TOK_CLOSE_ARRAY) {
                in_array = 0;
            } else if (token == PDF_TOK_STRING) {
                decode_font_bytes(ctx, font, out, (unsigned char *)lex.scratch, lex.len, args);
                seen_string = 1;
            } else if (in_array && (token == PDF_TOK_REAL || token == PDF_TOK_INT)) {
                double adjustment = token == PDF_TOK_INT ? (double)lex.i : (double)lex.f;
                args->out_number -= adjustment;
                if (adjustment < -260 && seen_string) {
                    unsigned char *data;
                    size_t n = fz_buffer_storage(ctx, out, &data);
                    if (n && data[n - 1] != ' ')
                        fz_append_byte(ctx, out, ' ');
                }
            } else if (token != PDF_TOK_REAL && token != PDF_TOK_INT && token != PDF_TOK_KEYWORD) {
                fz_throw(ctx, FZ_ERROR_SYNTAX, "Invalid PDF text operator");
            }
        }
    }
    fz_always(ctx) {
        fz_drop_stream(ctx, stream);
        pdf_lexbuf_fin(ctx, &lex);
    }
    fz_catch(ctx)
        fz_rethrow(ctx);
}

static void font_text(pcmo_doc *doc, pdf_obj *obj, pcmo_args *args, int encode)
{
    fz_context *ctx = doc->ctx;
    pdf_font_desc *font = NULL;
    fz_buffer *output = NULL;
    fz_var(font);
    fz_var(output);
    if ((!args->data && args->size) || args->size > 1024 * 1024)
        fz_throw(ctx, FZ_ERROR_LIMIT, "PDF text exceeds the editing limit");
    fz_try(ctx) {
        font = pdf_load_font(ctx, doc->pdf, NULL, obj);
        if (!font || !font->encoding || font->wmode)
            fz_throw(ctx, FZ_ERROR_UNSUPPORTED, "This font writing mode cannot be edited");
        output = fz_new_buffer(ctx, 128);
        if (encode)
            encode_font_bytes(ctx, font, output, args->data, args->size, args);
        else
            decode_text_show(ctx, font, output, args);
        unsigned char *data;
        size_t size = fz_buffer_storage(ctx, output, &data);
        bytes_out(ctx, args, data, size, PCMO_CONTENT_LIMIT);
    }
    fz_always(ctx) {
        fz_drop_buffer(ctx, output);
        pdf_drop_font(ctx, font);
    }
    fz_catch(ctx)
        fz_rethrow(ctx);
}

static void execute(pcmo_doc *doc, int32_t op, pcmo_args *a)
{
    fz_context *ctx = doc->ctx;
    pdf_document *pdf = doc->pdf;
    pdf_obj *obj = get_from(ctx, a->source ? a->source : doc, a->object), *val;
    const char *s;
    size_t n;
    switch (op) {
    case PCMO_TRAILER: a->result = PCMO_TRAILER_REF; break;
    case PCMO_ROOT: a->result = retain(doc, pdf_dict_get(ctx, pdf_trailer(ctx, pdf), PDF_NAME(Root))); break;
    case PCMO_VERSION: a->out_integer = pdf_version(ctx, pdf); break;
    case PCMO_IS_ENCRYPTED: a->out_integer = pdf->crypt != NULL; break;
    case PCMO_IS_LINEARIZED: a->out_integer = pdf->has_linearization_object; break;
    case PCMO_PAGE_COUNT: a->out_integer = pdf_count_pages(ctx, pdf); break;
    case PCMO_PAGE: a->result = retain(doc, pdf_lookup_page_obj(ctx, pdf, a->index)); break;
    case PCMO_FLATTEN_INHERITANCE:
        for (int i = 0, count = pdf_count_pages(ctx, pdf); i < count; ++i)
            pdf_flatten_inheritable_page_items(ctx, pdf_lookup_page_obj(ctx, pdf, i));
        break;
    case PCMO_RESET_PAGE_TREE:
        pdf_drop_page_tree(ctx, pdf);
        pdf->linear_page_count = 0;
        break;
    case PCMO_INSERT_PAGE: insert_page(doc, a->source ? a->source : doc, obj, a->index); break;
    case PCMO_DELETE_PAGE: pdf_delete_page(ctx, pdf, pdf_lookup_page_number(ctx, pdf, obj)); break;
    case PCMO_IMPORT: {
        if (!a->source)
            fz_throw(ctx, FZ_ERROR_ARGUMENT, "A source document is required");
        int budget = (int)PCMO_OBJECT_LIMIT;
        a->result = own(doc, import_value(doc, import_map(doc, a->source), obj, 0, &budget));
        break;
    }
    case PCMO_XREF_LENGTH: a->out_integer = pdf_xref_len(ctx, pdf); break;
    case PCMO_REFERENCE:
        if (a->index > 0 && a->index < pdf_xref_len(ctx, pdf)) {
            pdf_xref_entry *entry = pdf_get_xref_entry_no_change(ctx, pdf, a->index);
            if (entry && (entry->type == 'n' || entry->type == 'o')) {
                int gen = entry->type == 'n' ? entry->gen : 0;
                if (a->option < 0 || a->option == gen)
                    a->result = own(doc, pdf_new_indirect(ctx, pdf, a->index, gen));
            }
        }
        break;
    case PCMO_KIND: a->flags = kind(ctx, obj); break;
    case PCMO_OBJECT_NUMBER: a->out_integer = pdf_to_num(ctx, obj); break;
    case PCMO_GENERATION: a->out_integer = pdf_to_gen(ctx, obj); break;
    case PCMO_DICT_COUNT: a->out_integer = pdf_dict_len(ctx, obj); break;
    case PCMO_DICT_KEY: prefixed_name_out(ctx, a, pdf_to_name(ctx, pdf_dict_get_key(ctx, obj, a->index))); break;
    case PCMO_DICT_GET: a->result = retain(doc, pdf_dict_gets(ctx, obj, name_arg(ctx, a->name))); break;
    case PCMO_DICT_PUT: pdf_dict_puts(ctx, obj, name_arg(ctx, a->name), get(doc, a->value)); break;
    case PCMO_DICT_DELETE: pdf_dict_dels(ctx, obj, name_arg(ctx, a->name)); break;
    case PCMO_ARRAY_COUNT: a->out_integer = pdf_array_len(ctx, obj); break;
    case PCMO_ARRAY_GET: a->result = retain(doc, pdf_array_get(ctx, obj, a->index)); break;
    case PCMO_ARRAY_SET: pdf_array_put(ctx, obj, a->index, get(doc, a->value)); break;
    case PCMO_ARRAY_ADD: pdf_array_push(ctx, obj, get(doc, a->value)); break;
    case PCMO_ARRAY_DELETE: pdf_array_delete(ctx, obj, a->index); break;
    case PCMO_INTEGER: a->out_integer = pdf_to_int64(ctx, obj); break;
    case PCMO_NUMBER: a->out_number = pdf_is_int(ctx, obj) ? (double)pdf_to_int64(ctx, obj) : pdf_to_real(ctx, obj); break;
    case PCMO_BOOL: a->out_integer = pdf_to_bool(ctx, obj); break;
    case PCMO_NAME: prefixed_name_out(ctx, a, pdf_to_name(ctx, obj)); break;
    case PCMO_STRING: s = pdf_to_string(ctx, obj, &n); bytes_out(ctx, a, s, n, PCMO_CONTENT_LIMIT); break;
    case PCMO_TEXT: s = pdf_to_text_string(ctx, obj); bytes_out(ctx, a, s, strlen(s), PCMO_CONTENT_LIMIT); break;
    case PCMO_NEW_DICT: a->result = own(doc, pdf_new_dict(ctx, pdf, 8)); break;
    case PCMO_NEW_ARRAY: a->result = own(doc, pdf_new_array(ctx, pdf, 8)); break;
    case PCMO_NEW_INT: a->result = own(doc, pdf_new_int(ctx, a->integer)); break;
    case PCMO_NEW_REAL:
        if (!isfinite((float)a->number))
            fz_throw(ctx, FZ_ERROR_ARGUMENT, "A PDF number is out of range");
        a->result = own(doc, pdf_new_real(ctx, (float)a->number));
        break;
    case PCMO_NEW_BOOL: a->result = retain(doc, a->integer ? PDF_TRUE : PDF_FALSE); break;
    case PCMO_NEW_NAME: a->result = own(doc, pdf_new_name(ctx, name_arg(ctx, a->name))); break;
    case PCMO_NEW_STRING: a->result = own(doc, pdf_new_string(ctx, a->data ? a->data : "", a->size)); break;
    case PCMO_NEW_TEXT: a->result = own(doc, pdf_new_text_string(ctx, a->data ? a->data : "")); break;
    case PCMO_INDIRECT: a->result = own(doc, pdf_add_object(ctx, pdf, obj)); break;
    case PCMO_NEW_STREAM:
    case PCMO_STREAM_REPLACE: {
        if (a->size && !a->data)
            fz_throw(ctx, FZ_ERROR_ARGUMENT, "A PDF stream buffer is required");
        fz_buffer *buffer = fz_new_buffer_from_copied_data(ctx, a->data ? a->data : (const void *)"", a->size);
        fz_try(ctx) {
            if (op == PCMO_NEW_STREAM)
                a->result = own(doc, pdf_add_stream(ctx, pdf, buffer, NULL, 0));
            else {
                pdf_obj *dict = pdf_resolve_indirect(ctx, obj);
                val = get(doc, a->value);
                if (!pdf_is_null(ctx, val))
                    pdf_dict_put(ctx, dict, PDF_NAME(Filter), val);
                if (a->index)
                    pdf_dict_put(ctx, dict, PDF_NAME(DecodeParms), get(doc, (pcmo_ref)a->index));
                else
                    pdf_dict_del(ctx, dict, PDF_NAME(DecodeParms));
                pdf_update_stream(ctx, pdf, obj, buffer, !pdf_is_null(ctx, val));
            }
        }
        fz_always(ctx)
            fz_drop_buffer(ctx, buffer);
        fz_catch(ctx)
            fz_rethrow(ctx);
        break;
    }
    case PCMO_STREAM_READ:
    case PCMO_PAGE_CONTENT: read_stream(doc, obj, op, a); break;
    case PCMO_STREAM_DICT: a->result = retain(doc, pdf_resolve_indirect(ctx, obj)); break;
    case PCMO_SERIALIZE_OBJECT: {
        char scratch[1024];
        char *text = pdf_sprint_obj(ctx, scratch, sizeof(scratch), &n,
            a->option ? pdf_resolve_indirect(ctx, obj) : obj, 1, 1);
        fz_try(ctx)
            bytes_out(ctx, a, text, n, PCMO_CONTENT_LIMIT);
        fz_always(ctx)
            if (text != scratch) fz_free(ctx, text);
        fz_catch(ctx)
            fz_rethrow(ctx);
        break;
    }
    case PCMO_RESET_WRITE: reset_write(doc); break;
    case PCMO_SET_ENCRYPTION: set_encryption(doc, a); break;
    case PCMO_SET_OBJECT_STREAMS: doc->write.do_use_objstms = a->option; doc->write.do_compress = a->option; break;
    case PCMO_SET_MIN_VERSION: if (pdf->version < a->index) pdf->version = a->index; break;
    case PCMO_WRITE: write_pdf(doc, a); break;
    case PCMO_VALIDATE: validate_document(doc, a->option, a); break;
    case PCMO_WARNING:
        fz_flush_warnings(ctx);
        a->out_integer = doc->warnings;
        if (doc->warnings && a->option) {
            bytes_out(ctx, a, doc->last_warning, strlen(doc->last_warning), sizeof(doc->last_warning));
            doc->warnings = 0;
        }
        break;
    case PCMO_CLEAR_OBJECTS: clear_objects(doc); break;
    case PCMO_TEXT_SHOW: font_text(doc, obj, a, 0); break;
    case PCMO_FONT_ENCODE: font_text(doc, obj, a, 1); break;
    case PCMO_INLINE_IMAGE_END: a->out_integer = inline_image_end(doc, obj, a->data, a->size); break;
    default: fz_throw(ctx, FZ_ERROR_ARGUMENT, "Unknown PDF object operation");
    }
}

int PCM_CALL pcmo_call(pcmo_doc *doc, int32_t operation, pcmo_args *args, pcm_error *error)
{
    if (!doc || !args || args->size > PCMO_BYTE_LIMIT)
        return report(error, PCM_INVALID, "Invalid PDF object operation arguments");
    fz_try(doc->ctx)
        execute(doc, operation, args);
    fz_catch(doc->ctx) {
        pcmo_free(args->out_data);
        args->out_data = NULL;
        args->out_size = 0;
        return report(error, PCM_ERROR, fz_caught_message(doc->ctx));
    }
    return report(error, PCM_OK, NULL);
}
