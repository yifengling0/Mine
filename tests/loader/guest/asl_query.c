/* SPDX-License-Identifier: MIT */
#include <asl.h>
#include <stdio.h>
#include <string.h>

#define REQUIRE(condition) do { if (!(condition)) { fprintf(stderr, "asl-query:%d: %s\n", __LINE__, #condition); return 1; } } while (0)
int main(void) {
    aslclient client = asl_open("Mine.probe", "compatibility", 0);
    asl_object_t message = asl_new(ASL_TYPE_MSG);
    asl_object_t query = asl_new(ASL_TYPE_QUERY);
    REQUIRE(client && message && query && !asl_set(message, "Sample", "17"));
    REQUIRE(!asl_log(client, message, ASL_LEVEL_NOTICE, "entry %d", 17));
    REQUIRE(!asl_set(message, "Sample", "99"));
    REQUIRE(!asl_log(client, message, ASL_LEVEL_NOTICE, "entry %d", 99));
    REQUIRE(!asl_set(query, ASL_KEY_FACILITY, "compatibility"));
    REQUIRE(!asl_set_query(query, "Sample", "10", ASL_QUERY_OP_NUMERIC | ASL_QUERY_OP_GREATER));
    REQUIRE(!asl_set_query(query, "Sample", "20", ASL_QUERY_OP_NUMERIC | ASL_QUERY_OP_LESS));
    REQUIRE(!asl_set_query(query, ASL_KEY_MSG, "^ENTRY [0-9]+$", ASL_QUERY_OP_REGEX |
                          ASL_QUERY_OP_CASEFOLD | ASL_QUERY_OP_EQUAL));
    aslresponse items = asl_search(client, query);
    REQUIRE(items && asl_get_type(items) == ASL_TYPE_LIST);
    asl_object_t stored = aslresponse_next(items);
    REQUIRE(stored && !strcmp(asl_get(stored, ASL_KEY_MSG), "entry 17") &&
            !strcmp(asl_get(stored, ASL_KEY_SENDER), "Mine.probe") && !aslresponse_next(items));
    REQUIRE(!asl_set(stored, ASL_KEY_MSG, "changed"));
    aslresponse_free(items);
    items = asl_search(NULL, query);
    stored = aslresponse_next(items);
    REQUIRE(stored && !strcmp(asl_get(stored, ASL_KEY_MSG), "entry 17") && !aslresponse_next(items));
    aslresponse_free(items);
    asl_release(query);
    asl_release(message);
    asl_close(client);
    puts("diagnostics:ASL queries grouped filters and owned response");
    return 0;
}
