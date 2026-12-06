/* SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <xar/xar.h>

#define CHECK(test) do { if (!(test)) { fprintf(stderr, "XAR line %d: %s\n", __LINE__, #test); return 1; } } while (0)

int main(int argc, char **argv)
{
    CHECK(argc == 5);
    const char *archivePath = argv[1];
    const char *sourcePath = argv[2];
    const char *outputPath = argv[3];
    char embedded[] = "XAR data from a buffer";
    xar_t writer = xar_open(archivePath, WRITE);
    CHECK(writer && !xar_opt_set(writer, "compression", argv[4]));
    xar_file_t first = xar_add_frombuffer(writer, NULL, "in-memory", embedded, sizeof(embedded) - 1);
    CHECK(first && !xar_prop_set(first, "mine-note", "from-memory"));
    xar_file_t second = xar_add_frompath(writer, NULL, "from-path", sourcePath);
    CHECK(second && !xar_prop_set(second, "mine-note", "from-file"));
    xar_subdoc_t document = xar_subdoc_new(writer, "metadata");
    CHECK(document && !xar_subdoc_prop_set(document, "format-version", "2"));
    CHECK(!xar_close(writer));

    xar_t reader = xar_open(archivePath, READ);
    CHECK(reader);
    const char *value = NULL;
    document = xar_subdoc_first(reader);
    CHECK(document && !strcmp(xar_subdoc_name(document), "metadata") &&
          !xar_subdoc_prop_get(document, "format-version", &value) && !strcmp(value, "2"));
    xar_iter_t iterator = xar_iter_new();
    CHECK(iterator);
    unsigned files = 0;
    for (xar_file_t file = xar_file_first(reader, iterator); file; file = xar_file_next(iterator)) {
        char *path = xar_get_path(file);
        CHECK(path && (!strcmp(path, "in-memory") || !strcmp(path, "from-path")));
        int memory = !strcmp(path, "in-memory");
        free(path);
        CHECK(!xar_prop_get(file, "mine-note", &value) &&
              !strcmp(value, memory ? "from-memory" : "from-file"));
        CHECK(!xar_extract_tofile(reader, file, outputPath));
        FILE *stream = fopen(outputPath, "rb");
        char contents[64] = {0};
        const char *expected = memory ? embedded : "XAR data from a file\n";
        CHECK(stream && fread(contents, 1, sizeof(contents), stream) == strlen(expected));
        CHECK(!fclose(stream) && !strcmp(contents, expected));
        ++files;
    }
    xar_iter_free(iterator);
    CHECK(files == 2 && !xar_close(reader));
    printf("XAR %s file, buffer, properties and subdocument round trip passed\n", argv[4]);
    return 0;
}
