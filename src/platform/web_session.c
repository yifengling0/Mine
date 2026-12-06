/* SPDX-License-Identifier: MIT -- persistent WebKitGTK view over a private socket. */
#include "../../sdk/include/mine/web_session_abi.h"
#ifdef MINE_WEB_WPE
#include <cairo.h>
#include <wpe/webkit.h>
#include <wpe/wpe-platform.h>
#include <wpe/headless/wpe-headless.h>
#include <xkbcommon/xkbcommon.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include "../../sdk/include/mine/web_frame_abi.h"
#else
#include "web_engine.h"
#include <gtk/gtk.h>
#include <webkit2/webkit2.h>
#endif
#include <errno.h>
#include <glib-unix.h>
#include <math.h>
#include <libsoup/soup.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#define INPUT_WORLD "org.mine.input"
#define INPUT_HANDLER "__mineInputCompleted"

typedef struct {
    WebKitWebView *view;
    WebKitWebContext *context;
    WebKitUserContentManager *manager;
    WebKitCookieManager *cookies;
    WebKitWebsiteDataManager *data_manager;
    GMainLoop *store_loop;
    GByteArray *input;
    GHashTable *schemes, *scheme_tasks;
    uint32_t scheme_id;
    uint32_t width, height;
    uint32_t pending, active;
    gboolean pending_load, failed, disconnected;
    gboolean accelerated, focused, refresh_pending, refresh_again;
    gboolean snapshot_paint, rendered_again;
    guint refresh_source, input_source;
#ifdef MINE_WEB_WPE
    WPEModifiers buttons;
    double pointer_x,pointer_y;
    gboolean pointer_valid;
    WPEDisplay *display;
    WPEToplevel *toplevel;
    GHashTable *frames;
    uint64_t frame_serial,frame_rendered,frame_released,cpu_snapshots,shm_frames;
#else
    GdkModifierType buttons;
    GdkDevice *precise_scroll_source;
#endif
    cairo_surface_t *last_snapshot;
    uint32_t last_width, last_height;
    gboolean input_barrier;
    gboolean input_probe_done, input_probe_editable, input_context_focused;
    uint32_t input_barrier_kind;
    GQueue input_queue;
    size_t input_bytes;
} Session;

typedef struct {
    struct mine_web_session_packet packet;
    char bytes[];
} PendingInput;

typedef struct {
    Session *session;
    uint32_t id, width, height;
    gboolean refresh;
} Request;

static void queue_refresh(Session *, gboolean);
static void queue_rendered_refresh(Session *);
static Request *new_request(Session *, uint32_t);
static void stop_session(Session *);
static gboolean execute(Session *, const struct mine_web_session_packet *, const char *);

#ifdef MINE_WEB_WPE
static void mine_web_configure(WebKitSettings *,uint32_t,gboolean);
#endif

static void input_synchronized(Session *session) {
    session->input_barrier = FALSE;
    while (!session->input_barrier && !g_queue_is_empty(&session->input_queue)) {
        PendingInput *input = g_queue_pop_head(&session->input_queue);
        session->input_bytes -= input->packet.length;
        gboolean valid = execute(session, &input->packet, input->bytes);
        g_free(input);
        if (!valid) { stop_session(session); break; }
    }
}

/* Mouse and Tab can move the DOM focus before the UI process receives the
 * corresponding editable state. The isolated observer acknowledges the real
 * trusted DOM event after default focus handling. A newly focused editor also
 * waits for the native input context. No event is replaced by JavaScript, and
 * normal key sequences add neither a round trip nor a synchronous GUI wait. */
static void synchronize_input(Session *session, uint32_t kind) {
    // Content-script-disabled views cannot run even an isolated observer;
    // retain native event delivery instead of waiting for an impossible ACK.
    if (!webkit_settings_get_enable_javascript(webkit_web_view_get_settings(session->view))) return;
    session->input_barrier = TRUE;
    session->input_barrier_kind = kind;
    session->input_probe_done = session->input_probe_editable = FALSE;
}

static void install_input_observer(WebKitUserContentManager *manager) {
    static const char source[] =
        "(() => {"
#ifndef MINE_WEB_WPE
        "let dirty = false; const repaint = () => { if (dirty) return; dirty = true;"
        "requestAnimationFrame(() => { dirty = false; webkit.messageHandlers." INPUT_HANDLER ".postMessage({kind:3}); }); };"
        "new MutationObserver(repaint).observe(document, {subtree:true, childList:true, characterData:true, attributes:true});"
        "addEventListener('input', repaint, true); addEventListener('scroll', repaint, true);"
#endif
        "const completed = kind => requestAnimationFrame(() => {"
        "const e = document.activeElement;"
        "const editable = !!(e && !e.disabled && !e.readOnly && (e.isContentEditable ||"
        "e.tagName === 'TEXTAREA' || (e.tagName === 'INPUT' &&"
        "['text','search','email','password','number','tel','url'].includes(e.type))));"
        "webkit.messageHandlers." INPUT_HANDLER ".postMessage({kind,editable});});"
        "addEventListener('mouseup', e => {if(e.isTrusted && e.button === 0) completed(1);}, true);"
        "addEventListener('keyup', e => {if(e.isTrusted && e.key === 'Tab') completed(2);}, true);"
        "})();";
    WebKitUserScript *script = webkit_user_script_new_for_world(source,
        WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES, WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START,
        INPUT_WORLD, NULL, NULL);
    webkit_user_content_manager_add_script(manager, script);
    webkit_user_script_unref(script);
}

/* Committed text belongs to the guest's input context. The hidden GTK window
 * has no compositor keyboard serial, so its platform IM module must not eat
 * already translated NSEvent text while waiting for a host IME response. */
typedef struct { WebKitInputMethodContext parent; Session *session; } MineWebInputContext;
typedef struct { WebKitInputMethodContextClass parent; } MineWebInputContextClass;
G_DEFINE_TYPE(MineWebInputContext, mine_web_input_context, WEBKIT_TYPE_INPUT_METHOD_CONTEXT)
#ifdef MINE_WEB_WPE
static gboolean filter_guest_key(WebKitInputMethodContext *context,gpointer key) {
    WPEEvent *event=key;
    if(wpe_event_get_event_type(event)!=WPE_EVENT_KEYBOARD_KEY_DOWN||
       wpe_event_get_modifiers(event)&(WPE_MODIFIER_KEYBOARD_CONTROL|WPE_MODIFIER_KEYBOARD_META))return FALSE;
    const char *text=wpe_event_get_user_data(event);
    if(!text||!*text)return FALSE;
    for(const char *at=text;*at;at=g_utf8_next_char(at)) {
        gunichar c=g_utf8_get_char(at);
        if(c<0x20||c==0x7f||(c>=0xf700&&c<=0xf8ff))return FALSE;
    }
    g_signal_emit_by_name(context,"committed",text);return TRUE;
}
#else
static gboolean filter_guest_key(WebKitInputMethodContext *context, GdkEventKey *event) {
    if (event->type != GDK_KEY_PRESS ||
        event->state & (GDK_CONTROL_MASK | GDK_META_MASK | GDK_SUPER_MASK) ||
        !event->string || !event->length) return FALSE;
    const char *end = event->string + event->length;
    for (const char *p = event->string; p < end; p = g_utf8_next_char(p)) {
        gunichar c = g_utf8_get_char(p);
        if (c < 0x20 || c == 0x7f || (c >= 0xf700 && c <= 0xf8ff)) return FALSE;
    }
    g_signal_emit_by_name(context, "committed", event->string);
    return TRUE;
}
#endif
static void empty_preedit(WebKitInputMethodContext *context, gchar **text, GList **underlines, guint *cursor) {
    (void)context;
    if (text) *text = g_strdup("");
    if (underlines) *underlines = NULL;
    if (cursor) *cursor = 0;
}
static void guest_context_focus_in(WebKitInputMethodContext *context) {
    Session *session = ((MineWebInputContext *)context)->session;
    session->input_context_focused = TRUE;
    if (session->input_barrier && session->input_probe_done && session->input_probe_editable)
        input_synchronized(session);
}
static void guest_context_focus_out(WebKitInputMethodContext *context) {
    ((MineWebInputContext *)context)->session->input_context_focused = FALSE;
}
static void mine_web_input_context_class_init(MineWebInputContextClass *klass) {
    WebKitInputMethodContextClass *context = WEBKIT_INPUT_METHOD_CONTEXT_CLASS(klass);
    context->filter_key_event = filter_guest_key;
    context->get_preedit = empty_preedit;
    context->notify_focus_in = guest_context_focus_in;
    context->notify_focus_out = guest_context_focus_out;
}
static void mine_web_input_context_init(MineWebInputContext *context) { (void)context; }

static void stop_session(Session *session) {
    if (session->store_loop)
        g_main_loop_quit(session->store_loop);
#ifndef MINE_WEB_WPE
    else if (gtk_main_level() > 0)
        gtk_main_quit();
#endif
}

static gboolean send_all(const void *bytes, size_t length) {
    const unsigned char *at = bytes;
    while (length) {
        ssize_t count = send(STDOUT_FILENO, at, length, MSG_NOSIGNAL);
        if (count < 0 && errno == EINTR)
            continue;
        if (count <= 0)
            return FALSE;
        at += count;
        length -= (size_t)count;
    }
    return TRUE;
}

static void emit(Session *session, uint32_t operation, uint32_t id, uint32_t detail,
                 const void *first, size_t first_length, const void *second, size_t second_length) {
    if (session->disconnected || second_length > MINE_WEB_SESSION_MAX_BODY ||
        first_length > MINE_WEB_SESSION_MAX_BODY - second_length)
        return;
    struct mine_web_session_packet header = {
        operation, id, detail, (uint32_t)(first_length + second_length)
    };
    if (!send_all(&header, sizeof(header)) || !send_all(first, first_length) ||
        !send_all(second, second_length)) {
        session->disconnected = TRUE;
        stop_session(session);
    }
}

static void emit_text(Session *session, uint32_t operation, uint32_t id, uint32_t detail,
                      const char *text) {
    emit(session, operation, id, detail, text, text ? strlen(text) : 0, NULL, 0);
}

static void navigation_changed(WebKitWebView *view, WebKitLoadEvent event, gpointer data) {
    Session *session = data;
    // A navigation can retire the document before its mouse-up observer runs.
    if (event == WEBKIT_LOAD_FINISHED && session->input_barrier)
        input_synchronized(session);
    static const uint32_t phases[] = {
        [WEBKIT_LOAD_STARTED] = MINE_WEB_STARTED,
        [WEBKIT_LOAD_REDIRECTED] = MINE_WEB_REDIRECTED,
        [WEBKIT_LOAD_COMMITTED] = MINE_WEB_COMMITTED,
        [WEBKIT_LOAD_FINISHED] = MINE_WEB_FINISHED,
    };
    if (event == WEBKIT_LOAD_STARTED) {
        session->active = session->pending;
        session->pending = 0;
        session->pending_load = FALSE;
        session->failed = FALSE;
    }
    if (!(event == WEBKIT_LOAD_FINISHED && session->failed))
        emit_text(session, MINE_WEB_NAVIGATION, session->active, phases[event],
                  webkit_web_view_get_uri(view));
    if (event == WEBKIT_LOAD_FINISHED) {
        session->active = 0;
        session->failed = FALSE;
    }
}

static gboolean navigation_failed(WebKitWebView *view, WebKitLoadEvent event, const gchar *uri,
                                  GError *error, gpointer data) {
    (void)view;
    (void)event;
    (void)uri;
    Session *session = data;
    session->failed = TRUE;
    emit_text(session, MINE_WEB_NAVIGATION, session->active, MINE_WEB_FAILED, error->message);
    return TRUE;
}

static void progress_changed(GObject *object, GParamSpec *property, gpointer data) {
    (void)property;
    Session *session = data;
    double progress = webkit_web_view_get_estimated_load_progress(WEBKIT_WEB_VIEW(object));
    emit(session, MINE_WEB_PROGRESS, session->active, (uint32_t)(progress * 1000000.0),
         NULL, 0, NULL, 0);
}

static void title_changed(GObject *object, GParamSpec *property, gpointer data) {
    (void)property;
    const char *title = webkit_web_view_get_title(WEBKIT_WEB_VIEW(object));
    if (!title || strlen(title) <= MINE_WEB_MAX_BYTES)
        emit_text(data, MINE_WEB_TITLE, 0, title != NULL, title);
}

static void script_message(WebKitUserContentManager *manager, 
#ifdef MINE_WEB_WPE
                           JSCValue *value,
#else
                           WebKitJavascriptResult *result,
#endif
                           gpointer data) {
    Session *session = data;
    GSignalInvocationHint *hint = g_signal_get_invocation_hint(manager);
    const char *name = hint ? g_quark_to_string(hint->detail) : NULL;
#ifndef MINE_WEB_WPE
    JSCValue *value = webkit_javascript_result_get_js_value(result);
#endif
    if (name && !strcmp(name, INPUT_HANDLER)) {
        if (value && jsc_value_is_object(value)) {
            g_autoptr(JSCValue) kind = jsc_value_object_get_property(value, "kind");
            g_autoptr(JSCValue) editable = jsc_value_object_get_property(value, "editable");
            if (kind && jsc_value_to_int32(kind) == 3) {
                queue_rendered_refresh(session);
            } else if (session->input_barrier && kind &&
                       jsc_value_to_int32(kind) == (int32_t)session->input_barrier_kind) {
                queue_rendered_refresh(session);
                session->input_probe_done = TRUE;
                session->input_probe_editable = editable && jsc_value_to_boolean(editable);
                if (!session->input_probe_editable || session->input_context_focused)
                    input_synchronized(session);
            }
        }
        return;
    }
    g_autofree char *json = value ? jsc_value_to_json(value, 0) : NULL;
    if (name && json)
        emit(session, MINE_WEB_SCRIPT_MESSAGE, 0, (uint32_t)strlen(name),
             name, strlen(name), json, strlen(json));
}

static void evaluated(GObject *object, GAsyncResult *result, gpointer data) {
    g_autofree Request *request = data;
    g_autoptr(GError) error = NULL;
    g_autoptr(JSCValue) value =
        webkit_web_view_evaluate_javascript_finish(WEBKIT_WEB_VIEW(object), result, &error);
    if (!value) {
        emit_text(request->session, MINE_WEB_RESULT, request->id, MINE_WEB_RESULT_ERROR,
                  error ? error->message : "JavaScript evaluation failed");
    } else if (jsc_value_is_undefined(value)) {
        emit_text(request->session, MINE_WEB_RESULT, request->id, MINE_WEB_RESULT_UNDEFINED, NULL);
    } else {
        g_autofree char *json = jsc_value_to_json(value, 0);
        uint32_t status = json && strlen(json) <= MINE_WEB_SESSION_MAX_BODY ?
                          MINE_WEB_RESULT_JSON : MINE_WEB_RESULT_ERROR;
        emit_text(request->session, MINE_WEB_RESULT, request->id, status,
                  status == MINE_WEB_RESULT_JSON ? json : "JavaScript result is not serializable");
    }
}

static void publish_pixels(Session *session, cairo_surface_t *image,
                           uint32_t width, uint32_t height, uint32_t id, gboolean explicit) {
    size_t length = (size_t)width * height * 4u;
    const unsigned char *pixels = cairo_image_surface_get_data(image);
    gboolean changed = !session->last_snapshot || session->last_width != width ||
        session->last_height != height ||
        memcmp(pixels, cairo_image_surface_get_data(session->last_snapshot), length);
    if (explicit || changed)
        emit(session, MINE_WEB_PIXELS, id, width, pixels, length, NULL, 0);
    if (changed) {
        if (session->last_snapshot)
            cairo_surface_destroy(session->last_snapshot);
        session->last_snapshot = cairo_surface_reference(image);
        session->last_width = width;
        session->last_height = height;
    }
}

static void snapshot(GObject *object, GAsyncResult *result, gpointer data) {
    g_autofree Request *request = data;
    g_autoptr(GError) error = NULL;
#ifdef MINE_WEB_WPE
    g_autoptr(WebKitImage) snapshot_image=webkit_web_view_get_snapshot_finish(WEBKIT_WEB_VIEW(object),result,&error);
    cairo_surface_t *image=NULL;
    if(snapshot_image) {
        GBytes *bytes=webkit_image_as_bytes(snapshot_image);
        size_t size=0;const void *data=g_bytes_get_data(bytes,&size);
        int width=webkit_image_get_width(snapshot_image),height=webkit_image_get_height(snapshot_image);
        guint stride=webkit_image_get_stride(snapshot_image);
        if(data&&width>0&&height>0&&stride>=(guint)width*4&&size>=(size_t)stride*height) {
            cairo_surface_t *source=cairo_image_surface_create_for_data((unsigned char*)data,CAIRO_FORMAT_ARGB32,width,height,stride);
            image=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,request->width,request->height);
            cairo_t *paint=cairo_create(image);cairo_scale(paint,(double)request->width/width,(double)request->height/height);
            cairo_set_source_surface(paint,source,0,0);cairo_paint(paint);cairo_destroy(paint);cairo_surface_destroy(source);cairo_surface_flush(image);
        }
    }
    Session *session=request->session;
#else
    cairo_surface_t *surface =
        webkit_web_view_get_snapshot_finish(WEBKIT_WEB_VIEW(object), result, &error);
    cairo_surface_t *image = surface ?
        mine_web_viewport_image(surface, (int)request->width, (int)request->height) : NULL;
    if (surface)
        cairo_surface_destroy(surface);
    Session *session = request->session;
    GdkFrameClock *clock = gtk_widget_get_frame_clock(GTK_WIDGET(session->view));
    if (clock) {
        // A snapshot can schedule a GTK paint of the very same rendered
        // frame. Suppress that paint's capture until this frame finishes,
        // without suppressing later document damage or polling while idle.
        session->snapshot_paint = TRUE;
        gdk_frame_clock_request_phase(clock, GDK_FRAME_CLOCK_PHASE_AFTER_PAINT);
    }
#endif
    if (request->refresh)
        session->refresh_pending = FALSE;
    if (!image) {
        emit_text(request->session, MINE_WEB_RESULT, request->id, MINE_WEB_RESULT_ERROR,
                  error ? error->message : "Web viewport snapshot failed");
    } else if (!request->refresh ||
               (request->width == session->width && request->height == session->height)) {
        // Explicit callers always receive their reply. Native repaint/input
        // notifications only send changed pixels, retaining the Cairo surface
        // itself instead of making a second full-size CPU copy for comparison.
        publish_pixels(session, image, request->width, request->height, request->id, !request->refresh);
    }
    if (image)
        cairo_surface_destroy(image);
    if (request->refresh && session->refresh_again) {
        session->refresh_again = FALSE;
        if (session->rendered_again) {
            session->rendered_again = FALSE;
            queue_rendered_refresh(session);
        } else queue_refresh(session, TRUE);
    }
}

#ifndef MINE_WEB_WPE
static gboolean refresh_view(gpointer data) {
    Session *session = data;
    session->refresh_source = 0;
    if (session->disconnected || !session->view)
        return G_SOURCE_REMOVE;
    Request *request = new_request(session, 0);
    request->refresh = TRUE;
    session->refresh_pending = TRUE;
    webkit_web_view_get_snapshot(session->view, WEBKIT_SNAPSHOT_REGION_VISIBLE,
                                 WEBKIT_SNAPSHOT_OPTIONS_NONE, NULL, snapshot, request);
    return G_SOURCE_REMOVE;
}
static void queue_refresh(Session *session, gboolean input) {
    if (session->disconnected || !session->view)
        return;
    if (session->refresh_pending) {
        // Snapshot generation can cause its own GTK draw. Only an actual new
        // input/resize asks for another capture while one is in flight.
        if (input) session->refresh_again = TRUE;
        return;
    }
    if (!session->refresh_source)
        session->refresh_source = g_timeout_add(16, refresh_view, session);
}
static void queue_rendered_refresh(Session *session) {
    if (session->disconnected || !session->view) return;
    if (session->refresh_pending) {
        session->refresh_again = session->rendered_again = TRUE;
        return;
    }
    // A DOM damage/finished-input notification already crossed the browser's
    // rendering turn. Capture it without another 16 ms debounce. GTK's draw
    // caused by a snapshot is still suppressed separately; it must not hide
    // real asynchronous document damage which happened in the same frame.
    if (session->refresh_source) g_source_remove(session->refresh_source);
    session->refresh_source = g_idle_add(refresh_view, session);
}
static gboolean view_drew(GtkWidget *view, cairo_t *context, gpointer data) {
    (void)view; (void)context;
    Session *session = data;
    if (!session->snapshot_paint) queue_refresh(session, FALSE);
    return FALSE;
}
static void frame_painted(GdkFrameClock *clock, gpointer data) {
    (void)clock;
    ((Session *)data)->snapshot_paint = FALSE;
}

#else
/* Native WPE buffer notifications carry actual GPU frames; automatic capture
 * must not turn the zero-readback display path back into CPU snapshots. */
static void queue_refresh(Session *session,gboolean input){(void)session;(void)input;}
static void queue_rendered_refresh(Session *session){(void)session;}
#endif

static gboolean valid_size(uint32_t width, uint32_t height) {
    return width && height && width <= MINE_WEB_MAX_SIDE && height <= MINE_WEB_MAX_SIDE &&
           (uint64_t)width * height <= MINE_WEB_MAX_PIXELS;
}

static void set_size(Session *session, uint32_t width, uint32_t height) {
    session->width = width;
    session->height = height;
#ifdef MINE_WEB_WPE
    if(session->toplevel)wpe_toplevel_resized(session->toplevel,width,height);
    wpe_view_resized(webkit_web_view_get_wpe_view(session->view),width,height);
#else
    GtkWidget *view = GTK_WIDGET(session->view);
    gtk_widget_set_size_request(view, (int)width, (int)height);
    // The widget request is a minimum: shrinking it does not shrink an
    // existing toplevel. Keep WebKit's actual CSS viewport at the guest size,
    // rather than cropping a snapshot of the previous, larger document.
    GtkWidget *window = gtk_widget_get_toplevel(view);
    if (GTK_IS_WINDOW(window))
        gtk_window_resize(GTK_WINDOW(window), (int)width, (int)height);
#endif
    queue_refresh(session, TRUE);
}

#ifndef MINE_WEB_WPE
static GdkModifierType input_modifiers(uint32_t flags) {
    return (flags & MINE_WEB_SHIFT ? GDK_SHIFT_MASK : 0) |
        (flags & MINE_WEB_CONTROL ? GDK_CONTROL_MASK : 0) |
        (flags & MINE_WEB_OPTION ? GDK_MOD1_MASK : 0) |
        (flags & MINE_WEB_COMMAND ? GDK_META_MASK : 0) |
        (flags & MINE_WEB_CAPS_LOCK ? GDK_LOCK_MASK : 0);
}
static GdkEvent *input_event(Session *session, GdkEventType type, gboolean keyboard) {
    GtkWidget *view = GTK_WIDGET(session->view);
    GdkWindow *window = gtk_widget_get_window(view);
    if (!window)
        return NULL;
    GdkEvent *event = gdk_event_new(type);
    event->any.window = g_object_ref(window);
    event->any.send_event = TRUE;
    GdkSeat *seat = gdk_display_get_default_seat(gtk_widget_get_display(view));
    GdkDevice *device = seat ? (keyboard ? gdk_seat_get_keyboard(seat) : gdk_seat_get_pointer(seat)) : NULL;
    if (device) {
        gdk_event_set_device(event, device);
        gdk_event_set_source_device(event, device);
    }
    return event;
}
static void input_focus(Session *session, gboolean focused) {
    if (session->focused == focused) return;
    GtkWidget *view = GTK_WIDGET(session->view);
    if (focused) gtk_widget_grab_focus(view);
    GdkEvent *event = input_event(session, GDK_FOCUS_CHANGE, TRUE);
    if (event) {
        event->focus_change.in = focused;
        gtk_widget_send_focus_change(view, event);
        gdk_event_free(event);
    }
    session->focused = focused;
    if (!focused) session->buttons = 0;
}
static uint32_t input_time(uint32_t time) {
    return time ? time : (uint32_t)(g_get_monotonic_time() / 1000);
}
static gboolean pointer_input(Session *session, const char *bytes, uint32_t length) {
    struct mine_web_pointer_event value;
    if (length != sizeof(value)) return FALSE;
    memcpy(&value, bytes, sizeof(value));
    if (!isfinite(value.x) || !isfinite(value.y) || value.action > MINE_WEB_POINTER_LEAVE ||
        value.button > 4 || value.reserved) return FALSE;
    GdkEventType type = value.action == MINE_WEB_POINTER_DOWN ? GDK_BUTTON_PRESS :
        value.action == MINE_WEB_POINTER_UP ? GDK_BUTTON_RELEASE :
        value.action == MINE_WEB_POINTER_ENTER ? GDK_ENTER_NOTIFY :
        value.action == MINE_WEB_POINTER_LEAVE ? GDK_LEAVE_NOTIFY : GDK_MOTION_NOTIFY;
    GdkEvent *event = input_event(session, type, FALSE);
    if (!event) return FALSE;
    GdkModifierType state = input_modifiers(value.modifiers) | session->buttons;
    uint32_t time = input_time(value.time_ms);
    if (type == GDK_BUTTON_PRESS || type == GDK_BUTTON_RELEASE) {
        if (type == GDK_BUTTON_PRESS) input_focus(session, TRUE);
        unsigned button = value.button == 0 ? 1 : value.button == 1 ? 3 : value.button == 2 ? 2 : value.button + 1;
        event->button.time = time;
        event->button.x = event->button.x_root = value.x;
        event->button.y = event->button.y_root = value.y;
        event->button.state = state;
        event->button.button = button;
        if (type == GDK_BUTTON_PRESS && value.click_count > 1) {
            // GDK normally queues a redundant ordinary press before the
            // multi-click press. Direct dispatch has no queue for WebKit to
            // peek, so deliver only the press carrying the correct count.
            event->type = value.click_count > 2 ? GDK_3BUTTON_PRESS : GDK_2BUTTON_PRESS;
        }
        gtk_widget_event(GTK_WIDGET(session->view), event);
        GdkModifierType mask = (GdkModifierType)(GDK_BUTTON1_MASK << (button - 1));
        if (type == GDK_BUTTON_PRESS) session->buttons |= mask;
        else session->buttons &= ~mask;
    } else if (type == GDK_MOTION_NOTIFY) {
        event->motion.time = time;
        event->motion.x = event->motion.x_root = value.x;
        event->motion.y = event->motion.y_root = value.y;
        event->motion.state = state;
        gtk_widget_event(GTK_WIDGET(session->view), event);
    } else {
        event->crossing.time = time;
        event->crossing.x = event->crossing.x_root = value.x;
        event->crossing.y = event->crossing.y_root = value.y;
        event->crossing.mode = GDK_CROSSING_NORMAL;
        event->crossing.detail = GDK_NOTIFY_NONLINEAR;
        event->crossing.focus = session->focused;
        event->crossing.state = state;
        gtk_widget_event(GTK_WIDGET(session->view), event);
    }
    gdk_event_free(event);
    if (type == GDK_BUTTON_RELEASE && value.button == 0) synchronize_input(session, 1);
    queue_refresh(session, TRUE);
    return TRUE;
}
static guint key_value(uint32_t code, const char *text, uint32_t length) {
    switch (code) {
    case 36: return GDK_KEY_Return; case 48: return GDK_KEY_Tab;
    case 51: return GDK_KEY_BackSpace; case 53: return GDK_KEY_Escape;
    case 76: return GDK_KEY_KP_Enter; case 114: return GDK_KEY_Insert;
    case 115: return GDK_KEY_Home; case 116: return GDK_KEY_Page_Up;
    case 117: return GDK_KEY_Delete; case 119: return GDK_KEY_End;
    case 121: return GDK_KEY_Page_Down; case 123: return GDK_KEY_Left;
    case 124: return GDK_KEY_Right; case 125: return GDK_KEY_Down; case 126: return GDK_KEY_Up;
    case 122: return GDK_KEY_F1; case 120: return GDK_KEY_F2; case 99: return GDK_KEY_F3;
    case 118: return GDK_KEY_F4; case 96: return GDK_KEY_F5; case 97: return GDK_KEY_F6;
    case 98: return GDK_KEY_F7; case 100: return GDK_KEY_F8; case 101: return GDK_KEY_F9;
    case 109: return GDK_KEY_F10; case 103: return GDK_KEY_F11; case 111: return GDK_KEY_F12;
    case 54: return GDK_KEY_Meta_R; case 55: return GDK_KEY_Meta_L;
    case 56: return GDK_KEY_Shift_L; case 60: return GDK_KEY_Shift_R;
    case 57: return GDK_KEY_Caps_Lock; case 58: return GDK_KEY_Alt_L; case 61: return GDK_KEY_Alt_R;
    case 59: return GDK_KEY_Control_L; case 62: return GDK_KEY_Control_R;
    default: return length ? gdk_unicode_to_keyval(g_utf8_get_char(text)) : GDK_KEY_VoidSymbol;
    }
}
static gboolean key_input(Session *session, const char *bytes, uint32_t length) {
    struct mine_web_key_event value;
    if (length < sizeof(value)) return FALSE;
    memcpy(&value, bytes, sizeof(value));
    const char *text = bytes + sizeof(value);
    if (value.pressed > 1 || value.text_length != length - sizeof(value) ||
        !g_utf8_validate(text, value.text_length, NULL)) return FALSE;
    guint keyval = key_value(value.key_code, text, value.text_length);
    if (keyval == GDK_KEY_VoidSymbol) return TRUE;
    input_focus(session, TRUE);
    GdkEvent *event = input_event(session, value.pressed ? GDK_KEY_PRESS : GDK_KEY_RELEASE, TRUE);
    if (!event) return FALSE;
    event->key.time = input_time(value.time_ms);
    event->key.state = input_modifiers(value.modifiers);
    event->key.keyval = keyval;
    event->key.length = value.text_length;
    event->key.string = g_strndup(text, value.text_length);
    GdkKeymapKey *keys = NULL; gint count = 0;
    if (gdk_keymap_get_entries_for_keyval(gdk_keymap_get_for_display(gtk_widget_get_display(GTK_WIDGET(session->view))), keyval, &keys, &count) && count) {
        event->key.hardware_keycode = keys[0].keycode;
        event->key.group = keys[0].group;
    }
    g_free(keys);
    event->key.is_modifier = value.key_code >= 54 && value.key_code <= 62;
    gtk_widget_event(GTK_WIDGET(session->view), event);
    gdk_event_free(event);
    if (!value.pressed && value.key_code == 48) synchronize_input(session, 2);
    queue_refresh(session, TRUE);
    return TRUE;
}
static GdkDevice *precise_scroll_source(Session *session) {
    if (!session->precise_scroll_source) {
        // The actual seat pointer remains the delivery device. This source
        // only describes the guest's pixel-precise scroll units, independently
        // of whether the host seat happens to expose a mouse or touchpad.
        // Query the opaque parent sizes instead of depending on GDK internals.
        static gsize source_type;
        if (g_once_init_enter(&source_type)) {
            GTypeQuery query;
            g_type_query(GDK_TYPE_DEVICE, &query);
            GType type = g_type_register_static_simple(GDK_TYPE_DEVICE, "MineGuestPreciseScrollSource",
                query.class_size, NULL, query.instance_size, NULL, 0);
            g_once_init_leave(&source_type, type);
        }
        GdkDisplay *display = gtk_widget_get_display(GTK_WIDGET(session->view));
        session->precise_scroll_source = g_object_new(source_type, "display", display,
            "name", "Mine guest precise scroll", "type", GDK_DEVICE_TYPE_SLAVE,
            "input-source", GDK_SOURCE_TOUCHPAD, "seat", gdk_display_get_default_seat(display), NULL);
    }
    return session->precise_scroll_source;
}
static gboolean scroll_input(Session *session, const char *bytes, uint32_t length) {
    struct mine_web_scroll_event value;
    if (length != sizeof(value)) return FALSE;
    memcpy(&value, bytes, sizeof(value));
    if (!isfinite(value.x) || !isfinite(value.y) || !isfinite(value.delta_x) || !isfinite(value.delta_y)) return FALSE;
    GdkEvent *event = input_event(session, GDK_SCROLL, FALSE);
    if (!event) return FALSE;
    event->scroll.time = input_time(value.time_ms);
    event->scroll.x = event->scroll.x_root = value.x;
    event->scroll.y = event->scroll.y_root = value.y;
    event->scroll.state = input_modifiers(value.modifiers) | session->buttons;
    event->scroll.direction = GDK_SCROLL_SMOOTH;
    if (value.precise) gdk_event_set_source_device(event, precise_scroll_source(session));
    // GTK smooth deltas use line-step units; WebKit's GTK line step is 40 CSS
    // pixels. NSEvent precise deltas are already pixels, ordinary deltas lines.
    double divisor = value.precise ? 40.0 : 1.0;
    event->scroll.delta_x = -value.delta_x / divisor;
    event->scroll.delta_y = -value.delta_y / divisor;
    event->scroll.is_stop = value.stopped != 0;
    gtk_widget_event(GTK_WIDGET(session->view), event);
    gdk_event_free(event);
    queue_refresh(session, TRUE);
    return TRUE;
}

#else
#include "web_session_wpe_input.inc"
#include "web_session_wpe_backend.inc"
#endif

static char *get_text(const char *bytes, uint32_t length) {
    return g_utf8_validate(bytes, length, NULL) ? g_strndup(bytes, length) : NULL;
}

static void scheme_error(WebKitURISchemeRequest *request, GIOErrorEnum code, const char *message) {
    g_autoptr(GError) error = g_error_new_literal(G_IO_ERROR, code, message);
    webkit_uri_scheme_request_finish_error(request, error);
}

static void scheme_requested(WebKitURISchemeRequest *request, gpointer data) {
    Session *session = data;
    const char *method = webkit_uri_scheme_request_get_http_method(request);
    const char *uri = webkit_uri_scheme_request_get_uri(request);
    g_autoptr(GInputStream) body = webkit_uri_scheme_request_get_http_body(request);
    if ((method && strcmp(method, "GET")) || body ||
        !uri || !*uri || strlen(uri) > MINE_WEB_MAX_BYTES) {
        scheme_error(request, G_IO_ERROR_NOT_SUPPORTED, "Unsupported custom scheme request");
        return;
    }
    if (g_hash_table_size(session->scheme_tasks) >= 128) {
        scheme_error(request, G_IO_ERROR_BUSY, "Too many pending custom scheme requests");
        return;
    }
    do {
        ++session->scheme_id;
    } while (!session->scheme_id ||
             g_hash_table_contains(session->scheme_tasks, GUINT_TO_POINTER(session->scheme_id)));
    g_hash_table_insert(session->scheme_tasks, GUINT_TO_POINTER(session->scheme_id), g_object_ref(request));
    emit_text(session, MINE_WEB_SCHEME_TASK, session->scheme_id, 0, uri);
}

static gboolean register_scheme(Session *session, const char *name) {
    if (!name || !g_ascii_islower(*name))
        return FALSE;
    for (const char *p = name + 1; *p; ++p) {
        if (!(g_ascii_islower(*p) || g_ascii_isdigit(*p) || strchr("+.-", *p)))
            return FALSE;
    }
    static const char *const builtins[] = {
        "about", "applewebdata", "blob", "data", "file", "ftp", "http", "https",
        "javascript", "safari-extension", "webkit-fake-url", "ws", "wss",
    };
    for (size_t i = 0; i < G_N_ELEMENTS(builtins); ++i) {
        if (!strcmp(name, builtins[i]))
            return FALSE;
    }
    if (g_hash_table_contains(session->schemes, name))
        return FALSE;
    webkit_web_context_register_uri_scheme(session->context, name, scheme_requested, session, NULL);
    g_hash_table_add(session->schemes, g_strdup(name));
    return TRUE;
}

static gboolean can_load_uri(Session *session, const char *uri) {
    if (!uri)
        return FALSE;
    if (g_str_has_prefix(uri, "https://") || g_str_has_prefix(uri, "http://") || !strcmp(uri, "about:blank"))
        return TRUE;
    g_autofree char *scheme = g_uri_parse_scheme(uri);
    g_autofree char *canonical = scheme ? g_ascii_strdown(scheme, -1) : NULL;
    return canonical && g_hash_table_contains(session->schemes, canonical);
}

static void cancel_schemes(Session *session) {
    GHashTableIter tasks;
    g_hash_table_iter_init(&tasks, session->scheme_tasks);
    gpointer id, pending;
    while (g_hash_table_iter_next(&tasks, &id, &pending)) {
        g_hash_table_iter_steal(&tasks);
        emit(session, MINE_WEB_SCHEME_STOP, GPOINTER_TO_UINT(id), 0, NULL, 0, NULL, 0);
        scheme_error(pending, G_IO_ERROR_CANCELLED, "Custom scheme request cancelled");
        g_object_unref(pending);
    }
}

static WebKitURISchemeResponse *scheme_response(const char *bytes, uint32_t length) {
    struct mine_web_scheme_response prefix;
    if (length < sizeof(prefix))
        return NULL;
    memcpy(&prefix, bytes, sizeof(prefix));
    length -= sizeof(prefix);
    if (!prefix.content_type_length || prefix.content_type_length > length ||
        prefix.content_type_length > MINE_WEB_SESSION_MAX_NAME ||
        prefix.status < 200 || prefix.status > 599)
        return NULL;
    uint32_t data_length = length - prefix.content_type_length;
    if (data_length > MINE_WEB_MAX_BYTES)
        return NULL;
    const char *data = bytes + sizeof(prefix);
    g_autofree char *content_type = get_text(data, prefix.content_type_length);
    if (!content_type || strpbrk(content_type, "\r\n"))
        return NULL;
    g_autoptr(GBytes) payload = g_bytes_new(data + prefix.content_type_length, data_length);
    g_autoptr(GInputStream) stream = g_memory_input_stream_new_from_bytes(payload);
    WebKitURISchemeResponse *response = webkit_uri_scheme_response_new(stream, data_length);
    webkit_uri_scheme_response_set_content_type(response, content_type);
    webkit_uri_scheme_response_set_status(response, prefix.status, NULL);
    return response;
}

static gboolean finish_scheme(Session *session, const struct mine_web_session_packet *packet,
                              const char *bytes) {
    gpointer key = GUINT_TO_POINTER(packet->detail);
    g_autoptr(WebKitURISchemeRequest) request = g_hash_table_lookup(session->scheme_tasks, key);
    if (!request)
        return TRUE; /* Completion can race with an already cancelled request. */
    g_hash_table_steal(session->scheme_tasks, key);
    if (packet->operation == MINE_WEB_SCHEME_FAIL) {
        g_autofree char *message = get_text(bytes, packet->length);
        scheme_error(request, G_IO_ERROR_FAILED, message && *message ? message : "Custom scheme request failed");
    } else {
        g_autoptr(WebKitURISchemeResponse) response = scheme_response(bytes, packet->length);
        if (response)
            webkit_uri_scheme_request_finish_with_response(request, response);
        else
            scheme_error(request, G_IO_ERROR_INVALID_DATA, "Invalid custom scheme response");
    }
    return TRUE;
}

static void queue_navigation(Session *session, uint32_t id) {
    cancel_schemes(session);
    if (session->pending_load)
        emit_text(session, MINE_WEB_NAVIGATION, session->pending, MINE_WEB_FAILED,
                  "Navigation was superseded");
    session->pending = id;
    session->pending_load = TRUE;
}

static Request *new_request(Session *session, uint32_t id) {
    Request *request = g_new(Request, 1);
    *request = (Request){session, id, session->width, session->height};
    return request;
}

_Static_assert(sizeof(struct mine_web_cookie_record) == 32, "Cookie protocol record size");

static gboolean append_cookie(GByteArray *output, SoupCookie *cookie) {
    const char *fields[] = {soup_cookie_get_name(cookie), soup_cookie_get_value(cookie),
                            soup_cookie_get_domain(cookie), soup_cookie_get_path(cookie)};
    size_t lengths[G_N_ELEMENTS(fields)];
    size_t size = sizeof(struct mine_web_cookie_record);
    for (size_t i = 0; i < G_N_ELEMENTS(fields); ++i) {
        if (!fields[i])
            return FALSE;
        lengths[i] = strlen(fields[i]);
        if (lengths[i] > MINE_WEB_SESSION_MAX_BODY - size)
            return FALSE;
        size += lengths[i];
    }
    if (size > MINE_WEB_SESSION_MAX_BODY - output->len)
        return FALSE;
    GDateTime *expiry = soup_cookie_get_expires(cookie);
    struct mine_web_cookie_record record = {
        .expires_unix = expiry ? g_date_time_to_unix(expiry) : 0,
        .flags = (soup_cookie_get_secure(cookie) ? MINE_WEB_COOKIE_SECURE : 0) |
                 (soup_cookie_get_http_only(cookie) ? MINE_WEB_COOKIE_HTTP_ONLY : 0) |
                 (expiry ? MINE_WEB_COOKIE_HAS_EXPIRY : 0),
        .name_length = (uint32_t)lengths[0], .value_length = (uint32_t)lengths[1],
        .domain_length = (uint32_t)lengths[2], .path_length = (uint32_t)lengths[3],
    };
    g_byte_array_append(output, (const guint8 *)&record, sizeof(record));
    for (size_t i = 0; i < G_N_ELEMENTS(fields); ++i)
        g_byte_array_append(output, (const guint8 *)fields[i], (guint)lengths[i]);
    return TRUE;
}

static void cookies_loaded(GObject *object, GAsyncResult *result, gpointer data) {
    g_autofree Request *request = data;
    g_autoptr(GError) error = NULL;
    GList *cookies = webkit_cookie_manager_get_all_cookies_finish(WEBKIT_COOKIE_MANAGER(object),
                                                                 result, &error);
    g_autoptr(GByteArray) output = g_byte_array_new();
    uint32_t count = 0;
    gboolean encoded = !error;
    for (GList *it = cookies; it && encoded; it = it->next) {
        encoded = append_cookie(output, it->data);
        ++count;
    }
    g_list_free_full(cookies, (GDestroyNotify)soup_cookie_free);
    if (encoded)
        emit(request->session, MINE_WEB_COOKIES, request->id, count,
             output->data, output->len, NULL, 0);
    else
        emit_text(request->session, MINE_WEB_RESULT, request->id, MINE_WEB_RESULT_ERROR,
                  error ? error->message : "Cookie response is too large or invalid");
}

static SoupCookie *cookie_to_delete(const char *bytes, uint32_t length) {
    struct mine_web_cookie_record record;
    if (length < sizeof(record))
        return NULL;
    memcpy(&record, bytes, sizeof(record));
    const uint32_t allowed = MINE_WEB_COOKIE_SECURE | MINE_WEB_COOKIE_HTTP_ONLY | MINE_WEB_COOKIE_HAS_EXPIRY;
    uint64_t size = (uint64_t)record.name_length + record.value_length + record.domain_length +
                    record.path_length;
    if (size != length - sizeof(record) || record.reserved || (record.flags & ~allowed) ||
        !record.name_length || !record.domain_length || !record.path_length)
        return NULL;
    bytes += sizeof(record);
    g_autofree char *name = get_text(bytes, record.name_length);
    bytes += record.name_length;
    g_autofree char *value = get_text(bytes, record.value_length);
    bytes += record.value_length;
    g_autofree char *domain = get_text(bytes, record.domain_length);
    bytes += record.domain_length;
    g_autofree char *path = get_text(bytes, record.path_length);
    if (!name || !value || !domain || !path || path[0] != '/')
        return NULL;
    SoupCookie *cookie = soup_cookie_new(name, value, domain, path, -1);
    if (cookie) {
        soup_cookie_set_secure(cookie, !!(record.flags & MINE_WEB_COOKIE_SECURE));
        soup_cookie_set_http_only(cookie, !!(record.flags & MINE_WEB_COOKIE_HTTP_ONLY));
    }
    return cookie;
}

static void cookies_changed(WebKitCookieManager *manager, gpointer data) {
    (void)manager;
    emit_text(data, MINE_WEB_COOKIES_CHANGED, 0, 0, NULL);
}

static void cookie_deleted(GObject *object, GAsyncResult *result, gpointer data) {
    g_autofree Request *request = data;
    g_autoptr(GError) error = NULL;
    gboolean removed = webkit_cookie_manager_delete_cookie_finish(WEBKIT_COOKIE_MANAGER(object),
                                                                  result, &error);
    emit_text(request->session, MINE_WEB_RESULT, request->id,
              removed ? MINE_WEB_RESULT_UNDEFINED : MINE_WEB_RESULT_ERROR,
              removed ? NULL : error ? error->message : "Cookie deletion failed");
}

static void data_cleared(GObject *object, GAsyncResult *result, gpointer data) {
    g_autofree Request *request = data;
    g_autoptr(GError) error = NULL;
    gboolean ok = webkit_website_data_manager_clear_finish(WEBKIT_WEBSITE_DATA_MANAGER(object), result, &error);
    emit_text(request->session, MINE_WEB_RESULT, request->id, ok ? MINE_WEB_RESULT_UNDEFINED : MINE_WEB_RESULT_ERROR,
              error ? error->message : NULL);
}

static WebKitWebsiteDataTypes website_data_types(uint32_t mask) {
    WebKitWebsiteDataTypes types = 0;
    if (mask & MINE_WEB_DATA_MEMORY_CACHE) types |= WEBKIT_WEBSITE_DATA_MEMORY_CACHE;
    if (mask & MINE_WEB_DATA_DISK_CACHE) types |= WEBKIT_WEBSITE_DATA_DISK_CACHE;
#ifndef MINE_WEB_WPE
    if (mask & MINE_WEB_DATA_OFFLINE_APPLICATION_CACHE) types |= WEBKIT_WEBSITE_DATA_OFFLINE_APPLICATION_CACHE;
#endif
    if (mask & MINE_WEB_DATA_SESSION_STORAGE) types |= WEBKIT_WEBSITE_DATA_SESSION_STORAGE;
    if (mask & MINE_WEB_DATA_LOCAL_STORAGE) types |= WEBKIT_WEBSITE_DATA_LOCAL_STORAGE;
#ifndef MINE_WEB_WPE
    if (mask & MINE_WEB_DATA_WEBSQL_DATABASES) types |= WEBKIT_WEBSITE_DATA_WEBSQL_DATABASES;
#endif
    if (mask & MINE_WEB_DATA_INDEXEDDB_DATABASES) types |= WEBKIT_WEBSITE_DATA_INDEXEDDB_DATABASES;
    if (mask & MINE_WEB_DATA_COOKIES) types |= WEBKIT_WEBSITE_DATA_COOKIES;
    if (mask & MINE_WEB_DATA_SERVICE_WORKER_REGISTRATIONS) types |= WEBKIT_WEBSITE_DATA_SERVICE_WORKER_REGISTRATIONS;
    if (mask & MINE_WEB_DATA_DOM_CACHE) types |= WEBKIT_WEBSITE_DATA_DOM_CACHE;
    return types;
}

static gboolean mine_register_handler(WebKitUserContentManager *manager,const char *name,const char *world) {
#ifdef MINE_WEB_WPE
    return webkit_user_content_manager_register_script_message_handler(manager,name,world);
#else
    return world?webkit_user_content_manager_register_script_message_handler_in_world(manager,name,world):
        webkit_user_content_manager_register_script_message_handler(manager,name);
#endif
}
static void mine_unregister_handler(WebKitUserContentManager *manager,const char *name,const char *world) {
#ifdef MINE_WEB_WPE
    webkit_user_content_manager_unregister_script_message_handler(manager,name,world);
#else
    if(world)webkit_user_content_manager_unregister_script_message_handler_in_world(manager,name,world);
    else webkit_user_content_manager_unregister_script_message_handler(manager,name);
#endif
}

static void configure_view(WebKitWebView *view, uint32_t options, gboolean accelerated) {
    mine_web_configure(webkit_web_view_get_settings(view), options, accelerated);
#ifdef MINE_WEB_WPE
    WebKitColor background = {1, 1, 1, 1};
#else
    GdkRGBA background = {1, 1, 1, 1};
#endif
    if (options & MINE_WEB_TRANSPARENT_BACKGROUND) background.alpha = 0;
    webkit_web_view_set_background_color(view, &background);
}

static gboolean execute(Session *session, const struct mine_web_session_packet *packet,
                        const char *bytes) {
    WebKitWebView *view = session->view;
    g_autofree char *text = NULL;
    if (!view && packet->operation != MINE_WEB_GET_ALL_COOKIES && packet->operation != MINE_WEB_DELETE_COOKIE &&
        packet->operation != MINE_WEB_CLEAR_DATA)
        return FALSE;
    if (session->input_barrier && packet->operation >= MINE_WEB_POINTER &&
        packet->operation <= MINE_WEB_EDITING) {
        if (packet->length > MINE_WEB_SESSION_MAX_BODY - session->input_bytes)
            return FALSE;
        PendingInput *input = g_malloc(sizeof(*input) + packet->length);
        input->packet = *packet;
        memcpy(input->bytes, bytes, packet->length);
        session->input_bytes += packet->length;
        g_queue_push_tail(&session->input_queue, input);
        return TRUE;
    }
    switch (packet->operation) {
#ifdef MINE_WEB_WPE
    case MINE_WEB_FRAME_PRESENTED:
    case MINE_WEB_FRAME_RELEASED:
        return frame_acknowledged(session,packet->operation,bytes,packet->length);
#endif
    case MINE_WEB_BACKING_SCALE:
        if(packet->length||packet->detail<1||packet->detail>8)return FALSE;
#ifdef MINE_WEB_WPE
        wpe_toplevel_scale_changed(session->toplevel,packet->detail);
#endif
        return TRUE;
    case MINE_WEB_POINTER:
        return pointer_input(session, bytes, packet->length);
    case MINE_WEB_KEY:
        return key_input(session, bytes, packet->length);
    case MINE_WEB_SCROLL:
        return scroll_input(session, bytes, packet->length);
    case MINE_WEB_FOCUS:
        if (packet->length || packet->detail > 1) return FALSE;
        input_focus(session, packet->detail != 0);
        return TRUE;
    case MINE_WEB_INSERT_TEXT: {
        text = get_text(bytes, packet->length);
        if (!text) return FALSE;
        input_focus(session, TRUE);
        WebKitInputMethodContext *context = webkit_web_view_get_input_method_context(view);
        if (!context) return FALSE;
        g_signal_emit_by_name(context, "committed", text);
        queue_refresh(session, TRUE);
        return TRUE;
    }
    case MINE_WEB_EDITING: {
        static const char *commands[] = {NULL, WEBKIT_EDITING_COMMAND_COPY, WEBKIT_EDITING_COMMAND_CUT,
            WEBKIT_EDITING_COMMAND_PASTE, WEBKIT_EDITING_COMMAND_SELECT_ALL,
            WEBKIT_EDITING_COMMAND_UNDO, WEBKIT_EDITING_COMMAND_REDO};
        if (packet->length || !packet->detail || packet->detail >= G_N_ELEMENTS(commands)) return FALSE;
        webkit_web_view_execute_editing_command(view, commands[packet->detail]);
        queue_refresh(session, TRUE);
        return TRUE;
    }
    case MINE_WEB_OPTIONS:
        if (packet->length || packet->detail & ~(MINE_WEB_DISABLE_JAVASCRIPT |
            MINE_WEB_DISABLE_IMAGES | MINE_WEB_DISABLE_SCRIPT_WINDOWS | MINE_WEB_DISABLE_FULLSCREEN |
            MINE_WEB_TRANSPARENT_BACKGROUND)) return FALSE;
        configure_view(view, packet->detail, session->accelerated);
        if ((packet->detail & MINE_WEB_DISABLE_JAVASCRIPT) && session->input_barrier)
            input_synchronized(session);
        return TRUE;
    case MINE_WEB_CLEAR_DATA: {
        struct mine_web_clear_data clear;
        if (packet->length != sizeof(clear) || packet->detail) return FALSE;
        memcpy(&clear, bytes, sizeof(clear));
        if (clear.reserved || !isfinite(clear.since_unix)) return FALSE;
        WebKitWebsiteDataTypes types = website_data_types(clear.types);
        double now = (double)g_get_real_time() / G_TIME_SPAN_SECOND;
        if (!types || clear.since_unix >= now) {
            emit_text(session, MINE_WEB_RESULT, packet->id, MINE_WEB_RESULT_UNDEFINED, NULL);
            return TRUE;
        }
        // WebKitGLib uses zero to clear all history and otherwise expects an age.
        GTimeSpan age = clear.since_unix <= 0 ? 0 : MAX(1, (GTimeSpan)((now - clear.since_unix) * G_TIME_SPAN_SECOND));
        webkit_website_data_manager_clear(session->data_manager, types, age, NULL, data_cleared,
                                          new_request(session, packet->id));
        return TRUE;
    }
    case MINE_WEB_GET_ALL_COOKIES:
        if (packet->length || packet->detail)
            return FALSE;
        webkit_cookie_manager_get_all_cookies(session->cookies, NULL, cookies_loaded,
                                              new_request(session, packet->id));
        return TRUE;
    case MINE_WEB_DELETE_COOKIE: {
        SoupCookie *cookie = packet->detail ? NULL : cookie_to_delete(bytes, packet->length);
        if (!cookie)
            return FALSE;
        webkit_cookie_manager_delete_cookie(session->cookies, cookie, NULL, cookie_deleted,
                                            new_request(session, packet->id));
        soup_cookie_free(cookie);
        return TRUE;
    }
    case MINE_WEB_LOAD_HTML: {
        uint32_t base = packet->detail;
        if (base > packet->length || packet->length - base > MINE_WEB_MAX_BYTES)
            return FALSE;
        text = get_text(bytes, base);
        if (!text)
            return FALSE;
        g_autoptr(GBytes) document = g_bytes_new(bytes + base, packet->length - base);
        queue_navigation(session, packet->id);
        webkit_web_view_load_bytes(view, document, "text/html", "UTF-8", base ? text : NULL);
        return TRUE;
    }
    case MINE_WEB_LOAD_URI:
        text = get_text(bytes, packet->length);
        if (!can_load_uri(session, text))
            return FALSE;
        queue_navigation(session, packet->id);
        webkit_web_view_load_uri(view, text);
        return TRUE;
    case MINE_WEB_EVALUATE:
        if (packet->length > MINE_WEB_MAX_BYTES || !g_utf8_validate(bytes, packet->length, NULL))
            return FALSE;
        webkit_web_view_evaluate_javascript(view, bytes, packet->length, NULL, NULL, NULL,
                                            evaluated, new_request(session, packet->id));
        return TRUE;
    case MINE_WEB_ADD_HANDLER:
    case MINE_WEB_REMOVE_HANDLER:
        if (!packet->length || packet->length > MINE_WEB_SESSION_MAX_NAME)
            return FALSE;
        text = get_text(bytes, packet->length);
        if (!text)
            return FALSE;
        if (packet->operation == MINE_WEB_ADD_HANDLER)
            return mine_register_handler(session->manager,text,NULL);
        mine_unregister_handler(session->manager,text,NULL);
        return TRUE;
    case MINE_WEB_ADD_USER_SCRIPT: {
        if (packet->detail > 3 || packet->length > MINE_WEB_MAX_BYTES) return FALSE;
        text = get_text(bytes, packet->length);
        if (!text) return FALSE;
        WebKitUserScript *script = webkit_user_script_new(text,
            packet->detail & 2 ? WEBKIT_USER_CONTENT_INJECT_TOP_FRAME : WEBKIT_USER_CONTENT_INJECT_ALL_FRAMES,
            packet->detail & 1 ? WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_END : WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START,
            NULL, NULL);
        webkit_user_content_manager_add_script(session->manager, script);
        webkit_user_script_unref(script);
        return TRUE;
    }
    case MINE_WEB_CLEAR_USER_SCRIPTS:
        if (packet->length) return FALSE;
        webkit_user_content_manager_remove_all_scripts(session->manager);
        install_input_observer(session->manager);
        return TRUE;
    case MINE_WEB_USER_AGENT:
        text = get_text(bytes, packet->length);
        if (!text)
            return FALSE;
        webkit_settings_set_user_agent(webkit_web_view_get_settings(view), *text ? text : NULL);
        return TRUE;
    case MINE_WEB_SNAPSHOT:
        if (packet->length)
            return FALSE;
#ifdef MINE_WEB_WPE
        ++session->cpu_snapshots;
        if(g_getenv("MINE_TRACE_GPU_UI"))g_printerr("mine: browser explicit CPU snapshot count=%llu\n",(unsigned long long)session->cpu_snapshots);
#endif
        webkit_web_view_get_snapshot(view, WEBKIT_SNAPSHOT_REGION_VISIBLE,
                                     WEBKIT_SNAPSHOT_OPTIONS_NONE, NULL, snapshot,
                                     new_request(session, packet->id));
        return TRUE;
    case MINE_WEB_RESIZE: {
        uint32_t size[2];
        if (packet->length != sizeof(size))
            return FALSE;
        memcpy(size, bytes, sizeof(size));
        if (!valid_size(size[0], size[1]))
            return FALSE;
        set_size(session, size[0], size[1]);
        return TRUE;
    }
    case MINE_WEB_STOP_LOADING:
        if (packet->length)
            return FALSE;
        cancel_schemes(session);
        webkit_web_view_stop_loading(view);
        return TRUE;
    case MINE_WEB_RELOAD:
        if (packet->length || !webkit_web_view_get_uri(view))
            return FALSE;
        queue_navigation(session, packet->id);
        webkit_web_view_reload(view);
        return TRUE;
    case MINE_WEB_GO_BACK:
    case MINE_WEB_GO_FORWARD: {
        gboolean back = packet->operation == MINE_WEB_GO_BACK;
        if (packet->length ||
            !(back ? webkit_web_view_can_go_back(view) : webkit_web_view_can_go_forward(view)))
            return FALSE;
        queue_navigation(session, packet->id);
        if (back)
            webkit_web_view_go_back(view);
        else
            webkit_web_view_go_forward(view);
        return TRUE;
    }
    case MINE_WEB_REGISTER_SCHEME:
        if (packet->detail || !packet->length || packet->length > MINE_WEB_SESSION_MAX_NAME)
            return FALSE;
        text = get_text(bytes, packet->length);
        return register_scheme(session, text);
    case MINE_WEB_SCHEME_FINISH:
    case MINE_WEB_SCHEME_FAIL:
        return finish_scheme(session, packet, bytes);
    default:
        return FALSE;
    }
}

static gboolean input_ready(gint fd, GIOCondition conditions, gpointer data) {
    (void)conditions;
    Session *session = data;
    unsigned char buffer[16384];
    ssize_t n = recv(fd, buffer, sizeof(buffer), MSG_DONTWAIT);
    if (n < 0 && (errno == EINTR || errno == EAGAIN))
        return G_SOURCE_CONTINUE;
    if (n > 0) {
        g_byte_array_append(session->input, buffer, (guint)n);
        while (!session->disconnected && session->input->len >= sizeof(struct mine_web_session_packet)) {
            struct mine_web_session_packet packet;
            memcpy(&packet, session->input->data, sizeof(packet));
            if (packet.length > MINE_WEB_SESSION_MAX_BODY)
                break;
            size_t full = sizeof(packet) + packet.length;
            if (session->input->len < full)
                return G_SOURCE_CONTINUE;
            const char *payload = (const char *)session->input->data + sizeof(packet);
            if (!execute(session, &packet, payload))
                emit_text(session, MINE_WEB_RESULT, packet.id, MINE_WEB_RESULT_ERROR,
                          "Unsupported or invalid WebKit command");
            g_byte_array_remove_range(session->input, 0, (guint)full);
        }
        if (!session->disconnected && session->input->len < sizeof(struct mine_web_session_packet))
            return G_SOURCE_CONTINUE;
    }
    session->disconnected = TRUE;
    session->input_source = 0;
    stop_session(session);
    return G_SOURCE_REMOVE;
}

static gboolean read_number(const char *text, uint32_t *value) {
    char *end = NULL;
    errno = 0;
    unsigned long parsed = strtoul(text, &end, 10);
    if (errno || end == text || *end || parsed > UINT32_MAX)
        return FALSE;
    *value = (uint32_t)parsed;
    return TRUE;
}

int mine_web_session_main(int argc, char **argv) {
    uint32_t width, height, options;
    if ((argc != 6 && argc != 7) || !read_number(argv[2], &width) || !read_number(argv[3], &height) ||
        !read_number(argv[4], &options) || !valid_size(width, height))
        return 2;
    gboolean store_only = !!(options & MINE_WEB_COOKIE_STORE_ONLY);
#ifdef MINE_WEB_WPE
    gboolean accelerated=TRUE;
    g_autoptr(WPEDisplay) display=store_only?NULL:create_display(argc==7?argv[6]:NULL);
    if(!store_only&&!display)return 1;
    g_autoptr(WebKitWebContext) context=webkit_web_context_new();
    g_autoptr(WebKitNetworkSession) network=NULL;
    if(*argv[5]) {
        if(!g_path_is_absolute(argv[5])||g_mkdir_with_parents(argv[5],0700))return 1;
        g_autofree char *cache=g_build_filename(argv[5],"Cache",NULL);
        network=webkit_network_session_new(argv[5],cache);
        g_autofree char *cookies=g_build_filename(argv[5],"Cookies.txt",NULL);
        webkit_cookie_manager_set_persistent_storage(webkit_network_session_get_cookie_manager(network),cookies,WEBKIT_COOKIE_PERSISTENT_STORAGE_TEXT);
    }else network=webkit_network_session_new_ephemeral();
#else
    if (!store_only && !gtk_init_check(NULL, NULL))
        return 1;
    gboolean accelerated = FALSE;
    GtkWidget *window = store_only ? NULL : mine_web_window(&accelerated);
    g_autoptr(WebKitWebContext) context = NULL;
    if (*argv[5]) {
        if (!g_path_is_absolute(argv[5]) || g_mkdir_with_parents(argv[5], 0700))
            return 1;
        g_autofree char *cache = g_build_filename(argv[5], "Cache", NULL);
        g_autoptr(WebKitWebsiteDataManager) store = webkit_website_data_manager_new(
            "base-data-directory", argv[5], "base-cache-directory", cache, NULL);
        context = webkit_web_context_new_with_website_data_manager(store);
        /* Soup's SQLite jar can delete sibling paths when a single cookie is removed. */
        g_autofree char *cookies = g_build_filename(argv[5], "Cookies.txt", NULL);
        webkit_cookie_manager_set_persistent_storage(webkit_web_context_get_cookie_manager(context),
                                                     cookies, WEBKIT_COOKIE_PERSISTENT_STORAGE_TEXT);
    } else {
        context = webkit_web_context_new_ephemeral();
    }
#endif
    g_autoptr(WebKitUserContentManager) manager = NULL;
    g_autoptr(GMainLoop) store_loop = g_main_loop_new(NULL, FALSE);
    g_autoptr(GByteArray) input = g_byte_array_new();
    g_autoptr(GHashTable) schemes = g_hash_table_new_full(g_str_hash, g_str_equal, g_free, NULL);
    g_autoptr(GHashTable) scheme_tasks = g_hash_table_new_full(g_direct_hash, g_direct_equal, NULL, g_object_unref);
    Session session = {.context = context,
#ifdef MINE_WEB_WPE
                       .cookies=webkit_network_session_get_cookie_manager(network),
                       .data_manager=webkit_network_session_get_website_data_manager(network),
                       .display=display,.frames=g_hash_table_new_full(g_int64_hash,g_int64_equal,g_free,buffer_free),
#else
                       .cookies=webkit_web_context_get_cookie_manager(context),
                       .data_manager=webkit_web_context_get_website_data_manager(context),
#endif
                       .accelerated = accelerated,
#ifdef MINE_WEB_WPE
                       .store_loop = store_loop,
#else
                       .store_loop = store_only ? store_loop : NULL,
#endif
                       .input = input, .schemes = schemes, .scheme_tasks = scheme_tasks};
    g_signal_connect(session.cookies, "changed", G_CALLBACK(cookies_changed), &session);
    if (!store_only) {
        manager = webkit_user_content_manager_new();
        WebKitWebView *view = g_object_new(WEBKIT_TYPE_WEB_VIEW, "web-context", context,
                                          "user-content-manager", manager,
#ifdef MINE_WEB_WPE
                                          "network-session",network,"display",display,
#endif
                                          NULL);
        WebKitSettings *settings = webkit_web_view_get_settings(view);
        configure_view(view,options,accelerated);
        webkit_settings_set_enable_developer_extras(settings, !!(options & MINE_WEB_DEVELOPER_EXTRAS));
        webkit_settings_set_allow_file_access_from_file_urls(settings, !!(options & MINE_WEB_FILE_ACCESS_FROM_FILES));
        session.view = view;
        session.manager = manager;
        mine_register_handler(manager,INPUT_HANDLER,INPUT_WORLD);
        install_input_observer(manager);
        WebKitInputMethodContext *input_context = g_object_new(mine_web_input_context_get_type(), NULL);
        ((MineWebInputContext *)input_context)->session = &session;
        webkit_web_view_set_input_method_context(view, input_context);
        g_object_unref(input_context);
#ifdef MINE_WEB_WPE
        WPEView *platform_view=webkit_web_view_get_wpe_view(view);
        g_object_set_data(G_OBJECT(platform_view),"mine-session",&session);
        session.toplevel=wpe_display_create_toplevel(display,1);
        wpe_toplevel_resized(session.toplevel,width,height);
        wpe_toplevel_state_changed(session.toplevel,WPE_TOPLEVEL_STATE_ACTIVE);
        wpe_view_set_toplevel(platform_view,session.toplevel);
        set_size(&session,width,height);wpe_view_set_visible(platform_view,TRUE);wpe_view_map(platform_view);
#else
        set_size(&session,width,height);
        gtk_container_add(GTK_CONTAINER(window),GTK_WIDGET(view));gtk_widget_show_all(window);
#endif
        g_signal_connect(manager, "script-message-received", G_CALLBACK(script_message), &session);
        g_signal_connect(view, "load-changed", G_CALLBACK(navigation_changed), &session);
        g_signal_connect(view, "load-failed", G_CALLBACK(navigation_failed), &session);
        g_signal_connect(view, "notify::estimated-load-progress", G_CALLBACK(progress_changed), &session);
        g_signal_connect(view, "notify::title", G_CALLBACK(title_changed), &session);
#ifndef MINE_WEB_WPE
        g_signal_connect_after(view, "draw", G_CALLBACK(view_drew), &session);
        GdkFrameClock *clock = gtk_widget_get_frame_clock(GTK_WIDGET(view));
        if (clock) g_signal_connect_after(clock, "after-paint", G_CALLBACK(frame_painted), &session);
#endif
    }
    session.input_source = g_unix_fd_add(STDIN_FILENO, G_IO_IN | G_IO_HUP | G_IO_ERR, input_ready, &session);
    /* Send the greeting before entering the loop. */
    struct mine_web_session_packet ready={MINE_WEB_READY,0,
#ifdef MINE_WEB_WPE
        store_only?0:1,
#else
        0,
#endif
        0};
    if (send_all(&ready, sizeof(ready))) {
#ifdef MINE_WEB_WPE
        g_main_loop_run(store_loop);
#else
        if(store_only)g_main_loop_run(store_loop);else gtk_main();
#endif
    }
    g_signal_handlers_disconnect_by_func(session.cookies, G_CALLBACK(cookies_changed), &session);
    if (session.input_source)
        g_source_remove(session.input_source);
    session.disconnected = TRUE;
    if (session.refresh_source)
        g_source_remove(session.refresh_source);
    cancel_schemes(&session);
    g_queue_clear_full(&session.input_queue, g_free);
#ifndef MINE_WEB_WPE
    g_clear_object(&session.precise_scroll_source);
#endif
    if (session.last_snapshot)
        cairo_surface_destroy(session.last_snapshot);
#ifdef MINE_WEB_WPE
    if(g_getenv("MINE_TRACE_GPU_UI"))g_printerr("mine: browser session summary exported=%llu rendered=%llu released=%llu outstanding=%u CPU-snapshots=%llu SHM-frames=%llu\n",(unsigned long long)session.frame_serial,(unsigned long long)session.frame_rendered,(unsigned long long)session.frame_released,g_hash_table_size(session.frames),(unsigned long long)session.cpu_snapshots,(unsigned long long)session.shm_frames);
    if(session.view){g_object_set_data(G_OBJECT(webkit_web_view_get_wpe_view(session.view)),"mine-session",NULL);g_object_unref(session.view);}
    g_clear_object(&session.toplevel);g_hash_table_unref(session.frames);
#else
    if(window)gtk_widget_destroy(window);
#endif
    return 0;
}
