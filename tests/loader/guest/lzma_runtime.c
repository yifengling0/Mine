/* SPDX-License-Identifier: MIT */
#include <lzma.h>
#include <stdio.h>
#include <string.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "liblzma line %d: %s\n", __LINE__, #condition); \
        return 1; \
    } \
} while (0)

static unsigned char input[4096], compressed[8192], output[sizeof(input)];

static int round_trip(lzma_check check, const unsigned char *source, size_t length) {
    size_t compressed_length = 0;
    CHECK(lzma_easy_buffer_encode(1, check, NULL, source, length, compressed,
                                  &compressed_length, sizeof(compressed)) == LZMA_OK);
    uint64_t memory = UINT64_MAX;
    size_t received = 0, written = 0;
    CHECK(lzma_stream_buffer_decode(&memory, 0, NULL, compressed, &received, compressed_length,
                                    output, &written, sizeof(output)) == LZMA_OK);
    CHECK(written == length && received == compressed_length && !memcmp(source, output, length));
    received = written = 0;
    CHECK(lzma_stream_buffer_decode(&memory, 0, NULL, compressed, &received, compressed_length - 1,
                                    output, &written, sizeof(output)) != LZMA_OK);
    return 0;
}

int main(void) {
    for (size_t index = 0; index < sizeof(input); ++index)
        input[index] = (unsigned char)(index ^ (index >> 5));
    CHECK(round_trip(LZMA_CHECK_CRC32, input, sizeof(input)) == 0);
    CHECK(round_trip(LZMA_CHECK_CRC64, input, sizeof(input)) == 0);
    CHECK(round_trip(LZMA_CHECK_SHA256, input, sizeof(input)) == 0);
    CHECK(round_trip(LZMA_CHECK_NONE, input, 0) == 0);

    lzma_stream stream = LZMA_STREAM_INIT;
    lzma_mt options = {.threads = 2, .preset = 1, .check = LZMA_CHECK_CRC64};
    CHECK(lzma_stream_encoder_mt(&stream, &options) == LZMA_OK);
    stream.next_in = input;
    stream.avail_in = sizeof(input);
    stream.next_out = compressed;
    stream.avail_out = sizeof(compressed);
    CHECK(lzma_code(&stream, LZMA_FINISH) == LZMA_STREAM_END);
    size_t compressed_length = stream.total_out;
    lzma_end(&stream);

    uint64_t memory = UINT64_MAX;
    size_t received = 0, written = 0;
    CHECK(lzma_stream_buffer_decode(&memory, 0, NULL, compressed, &received, compressed_length,
                                    output, &written, sizeof(output)) == LZMA_OK);
    CHECK(written == sizeof(input) && received == compressed_length && !memcmp(input, output, sizeof(input)));
    puts("liblzma buffer and threaded XZ round trips passed");
    return 0;
}
