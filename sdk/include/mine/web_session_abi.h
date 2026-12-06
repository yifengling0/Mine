/* SPDX-License-Identifier: MIT -- private Mine WebKit helper protocol. */
#pragma once
#include <stddef.h>
#include <stdint.h>
#include "web_abi.h"

#define MINE_WEB_SESSION_ARGUMENT "--mine-web-session-v1"
#define MINE_WEB_SESSION_MAX_BODY ((uint32_t)MINE_WEB_MAX_PIXELS * 4u)
#define MINE_WEB_SESSION_MAX_NAME 256u

enum mine_web_session_operation {
    /* Requests. Text is length-delimited UTF-8. */
    MINE_WEB_LOAD_HTML = 1,  /* detail = base URL bytes, followed by HTML */
    MINE_WEB_LOAD_URI,
    MINE_WEB_EVALUATE,
    MINE_WEB_ADD_HANDLER,
    MINE_WEB_REMOVE_HANDLER,
    MINE_WEB_USER_AGENT,
    MINE_WEB_SNAPSHOT,
    MINE_WEB_RESIZE,         /* body = two uint32_t dimensions */
    MINE_WEB_STOP_LOADING,
    MINE_WEB_RELOAD,
    MINE_WEB_GO_BACK,
    MINE_WEB_GO_FORWARD,
    MINE_WEB_GET_ALL_COOKIES, /* empty body */
    MINE_WEB_DELETE_COOKIE,   /* body = one mine_web_cookie_record and its fields */
    MINE_WEB_REGISTER_SCHEME,/* body = canonical scheme name */
    MINE_WEB_SCHEME_FINISH,  /* detail = task id, body = response prefix, content type, data */
    MINE_WEB_SCHEME_FAIL,    /* detail = task id, body = error description */
    MINE_WEB_ADD_USER_SCRIPT, /* detail bit 0 = end, bit 1 = main frame only; body = source */
    MINE_WEB_CLEAR_USER_SCRIPTS,
    MINE_WEB_POINTER,        /* body = mine_web_pointer_event */
    MINE_WEB_KEY,            /* body = mine_web_key_event, followed by UTF-8 */
    MINE_WEB_SCROLL,         /* body = mine_web_scroll_event */
    MINE_WEB_FOCUS,          /* detail = focused boolean, empty body */
    MINE_WEB_INSERT_TEXT,    /* body = committed UTF-8 */
    MINE_WEB_EDITING,        /* detail = mine_web_editing_command, empty body */
    MINE_WEB_OPTIONS,        /* detail = render options, empty body */
    MINE_WEB_FRAME_PRESENTED, /* uint64_t producer serial, Native only */
    MINE_WEB_FRAME_RELEASED,  /* uint64_t producer serial, Native only */
    MINE_WEB_BACKING_SCALE,   /* detail = integral backing scale 1..8 */
    MINE_WEB_CLEAR_DATA,      /* body = mine_web_clear_data */
    /* Events and replies. id is the request id, or zero for unsolicited events. */
    MINE_WEB_READY = 32,
    MINE_WEB_NAVIGATION,     /* detail = phase, body = URL or failure reason */
    MINE_WEB_PROGRESS,       /* detail = progress in millionths */
    MINE_WEB_SCRIPT_MESSAGE, /* detail = handler name bytes, followed by JSON */
    MINE_WEB_RESULT,         /* detail = result kind, body = JSON or error text */
    MINE_WEB_PIXELS,         /* detail = width, body = top-down BGRA pixels */
    MINE_WEB_COOKIES,        /* detail = record count, body = packed cookie records and fields */
    MINE_WEB_SCHEME_TASK,    /* id = helper task id, body = GET URL */
    MINE_WEB_SCHEME_STOP,    /* id = helper task id */
    MINE_WEB_TITLE,          /* UTF-8 document title, zero bytes when absent */
    MINE_WEB_DMABUF,         /* Native SCM_RIGHTS + mine_web_frame_wire; guest sees opaque token */
    MINE_WEB_COOKIES_CHANGED, /* unsolicited, no cookie values */
};

enum mine_web_input_modifiers {
    MINE_WEB_SHIFT = 1u << 0,
    MINE_WEB_CONTROL = 1u << 1,
    MINE_WEB_OPTION = 1u << 2,
    MINE_WEB_COMMAND = 1u << 3,
    MINE_WEB_CAPS_LOCK = 1u << 4,
};
enum mine_web_pointer_action {
    MINE_WEB_POINTER_MOVE = 0,
    MINE_WEB_POINTER_DOWN,
    MINE_WEB_POINTER_UP,
    MINE_WEB_POINTER_ENTER,
    MINE_WEB_POINTER_LEAVE,
};
enum mine_web_editing_command {
    MINE_WEB_EDIT_COPY = 1, MINE_WEB_EDIT_CUT, MINE_WEB_EDIT_PASTE,
    MINE_WEB_EDIT_SELECT_ALL, MINE_WEB_EDIT_UNDO, MINE_WEB_EDIT_REDO,
};
/* Coordinates are top-down CSS viewport units, independent of backing scale.
 * Button numbers retain NSEvent's 0=left, 1=right, 2=middle convention. */
struct mine_web_pointer_event {
    double x, y;
    uint32_t action, button, modifiers, time_ms, click_count, reserved;
};
struct mine_web_key_event {
    uint32_t pressed, key_code, modifiers, time_ms, text_length, repeat;
};
struct mine_web_scroll_event {
    double x, y, delta_x, delta_y;
    uint32_t modifiers, time_ms, precise, stopped;
};

enum mine_web_navigation_phase {
    MINE_WEB_STARTED = 1,
    MINE_WEB_REDIRECTED,
    MINE_WEB_COMMITTED,
    MINE_WEB_FINISHED,
    MINE_WEB_FAILED,
};
enum mine_web_result_kind {
    MINE_WEB_RESULT_JSON = 0,
    MINE_WEB_RESULT_UNDEFINED,
    MINE_WEB_RESULT_ERROR,
};
enum mine_web_session_options {
    MINE_WEB_DEVELOPER_EXTRAS = 1u << 0,
    MINE_WEB_FILE_ACCESS_FROM_FILES = 1u << 1,
    MINE_WEB_COOKIE_STORE_ONLY = 1u << 2,
};
/* Private wire values, independent of the browser backend's flags. */
enum mine_web_data_type {
    MINE_WEB_DATA_MEMORY_CACHE = 1u << 0,
    MINE_WEB_DATA_DISK_CACHE = 1u << 1,
    MINE_WEB_DATA_OFFLINE_APPLICATION_CACHE = 1u << 2,
    MINE_WEB_DATA_SESSION_STORAGE = 1u << 3,
    MINE_WEB_DATA_LOCAL_STORAGE = 1u << 4,
    MINE_WEB_DATA_WEBSQL_DATABASES = 1u << 5,
    MINE_WEB_DATA_INDEXEDDB_DATABASES = 1u << 6,
    MINE_WEB_DATA_COOKIES = 1u << 7,
    MINE_WEB_DATA_SERVICE_WORKER_REGISTRATIONS = 1u << 8,
    MINE_WEB_DATA_DOM_CACHE = 1u << 9,
};
struct mine_web_clear_data {
    double since_unix;
    uint32_t types, reserved;
};
enum mine_web_cookie_flags {
    MINE_WEB_COOKIE_SECURE = 1u << 0,
    MINE_WEB_COOKIE_HTTP_ONLY = 1u << 1,
    MINE_WEB_COOKIE_HAS_EXPIRY = 1u << 2,
};
/* Fixed 32-byte prefix followed by the name, value, domain and path bytes. */
struct mine_web_cookie_record {
    int64_t expires_unix;
    uint32_t flags;
    uint32_t name_length, value_length, domain_length, path_length;
    uint32_t reserved;
};
struct mine_web_scheme_response {
    uint32_t content_type_length;
    uint32_t status;
};
struct mine_web_session_packet {
    uint32_t operation;
    uint32_t id;
    uint32_t detail;
    uint32_t length;
};

#ifdef __cplusplus
extern "C" {
#endif
int mine_web_session_open(int width, int height, const char *data_directory,
                          uint32_t options, int32_t *child);
int mine_web_session_write(int fd, const struct mine_web_session_packet *, const void *body);
int mine_web_session_read(int fd, void *buffer, size_t length);
void mine_web_session_shutdown(int fd);
void mine_web_session_close(int fd, int32_t child);
#ifdef __cplusplus
}
#endif
