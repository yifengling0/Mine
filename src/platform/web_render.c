/* SPDX-License-Identifier: MIT -- render one HTML viewport using system WebKitGTK. */
#include "../../sdk/include/mine/web_abi.h"
#include "../../sdk/include/mine/render_protocol.h"
#include "../../sdk/include/mine/web_session_abi.h"
#include "web_engine.h"
#include <gtk/gtk.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <webkit2/webkit2.h>
static int width, height, status = 1;
static gboolean expired(gpointer unused) {
    (void)unused;
    gtk_main_quit();
    return G_SOURCE_REMOVE;
}
cairo_surface_t *mine_web_viewport_image(cairo_surface_t *snapshot, int width, int height) {
    cairo_surface_t *image = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
    cairo_t *cr = cairo_create(image);
    cairo_set_source_rgb(cr, 1, 1, 1);
    cairo_paint(cr);
    // Cairo applies the snapshot's device scale to return logical guest pixels.
    cairo_set_source_surface(cr, snapshot, 0, 0);
    cairo_paint(cr);
    cairo_surface_flush(image);
    gboolean valid = cairo_status(cr) == CAIRO_STATUS_SUCCESS &&
                     cairo_surface_status(image) == CAIRO_STATUS_SUCCESS;
    cairo_destroy(cr);
    if (!valid) {
        cairo_surface_destroy(image);
        return NULL;
    }
    return image;
}
static void snapshot(GObject *web, GAsyncResult *result, gpointer unused) {
    (void)unused;
    GError *error = NULL;
    cairo_surface_t *surface =
        webkit_web_view_get_snapshot_finish(WEBKIT_WEB_VIEW(web), result, &error);
    if (surface) {
        cairo_surface_t *out = mine_web_viewport_image(surface, width, height);
        if (out &&
            fwrite(cairo_image_surface_get_data(out), 4, (size_t)width * height, stdout) ==
                (size_t)width * height &&
            !fflush(stdout))
            status = 0;
        if (out)
            cairo_surface_destroy(out);
        cairo_surface_destroy(surface);
    } else if (error) {
        fprintf(stderr, "mine-web-render: %s\n", error->message);
        g_error_free(error);
    }
    gtk_main_quit();
}
static void loaded(WebKitWebView *web, WebKitLoadEvent event, gpointer unused) {
    (void)unused;
    if (event == WEBKIT_LOAD_FINISHED)
        webkit_web_view_get_snapshot(web, WEBKIT_SNAPSHOT_REGION_VISIBLE,
                                     WEBKIT_SNAPSHOT_OPTIONS_NONE, NULL, snapshot, NULL);
}
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

GtkWidget *mine_web_window(gboolean *accelerated) {
    *accelerated = FALSE;
#ifdef GDK_WINDOWING_WAYLAND
    if (GDK_IS_WAYLAND_DISPLAY(gdk_display_get_default())) {
        // A roleless surface can host a real GL context without creating a second desktop window.
        GtkWidget *window = gtk_window_new(GTK_WINDOW_TOPLEVEL);
        gtk_widget_realize(window);
        GdkWindow *native = gtk_widget_get_window(window);
        gdk_wayland_window_set_use_custom_surface(native);
        GdkGLContext *context = gdk_window_create_gl_context(native, NULL);
        if (context) {
            *accelerated = gdk_gl_context_realize(context, NULL);
            g_object_unref(context);
        }
        if (*accelerated) return window;
        gtk_widget_destroy(window);
    }
#endif
    g_setenv("WEBKIT_DISABLE_DMABUF_RENDERER", "1", FALSE);
    return gtk_offscreen_window_new();
}
void mine_web_configure(WebKitSettings *settings,uint32_t options,gboolean accelerated) {
    webkit_settings_set_enable_javascript(settings,!(options & MINE_WEB_DISABLE_JAVASCRIPT));
    webkit_settings_set_enable_fullscreen(settings, !(options & MINE_WEB_DISABLE_FULLSCREEN));
    webkit_settings_set_auto_load_images(settings,!(options & MINE_WEB_DISABLE_IMAGES));
    webkit_settings_set_javascript_can_open_windows_automatically(settings,!(options & MINE_WEB_DISABLE_SCRIPT_WINDOWS));
    webkit_settings_set_hardware_acceleration_policy(settings, accelerated ?
        WEBKIT_HARDWARE_ACCELERATION_POLICY_ALWAYS : WEBKIT_HARDWARE_ACCELERATION_POLICY_NEVER);
}
static int renderMain(int argc, char **argv,uint32_t options) {
    if (argc != 4)
        return 2;
    width = atoi(argv[2]);
    height = atoi(argv[3]);
    struct stat st;
    if (width < 1 || height < 1 || width > MINE_WEB_MAX_SIDE || height > MINE_WEB_MAX_SIDE ||
        (int64_t)width * height > MINE_WEB_MAX_PIXELS || fstat(0, &st) || st.st_size < 0 ||
        st.st_size > MINE_WEB_MAX_BYTES)
        return 2;
    char *input = g_malloc((size_t)st.st_size + 1);
    if (fread(input, 1, st.st_size, stdin) != (size_t)st.st_size)
        return 2;
    GBytes *document = g_bytes_new_take(input, st.st_size);
    if (!gtk_init_check(NULL, NULL))
        return 1;
    gboolean accelerated;
    GtkWidget *window = mine_web_window(&accelerated);
    WebKitWebContext *context = webkit_web_context_new_ephemeral();
    WebKitWebView *view = WEBKIT_WEB_VIEW(webkit_web_view_new_with_context(context));
    mine_web_configure(webkit_web_view_get_settings(view),options,accelerated);
    gtk_widget_set_size_request(GTK_WIDGET(view), width, height);
    gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));
    gtk_widget_show_all(window);
    g_signal_connect(view, "load-changed", G_CALLBACK(loaded), NULL);
    webkit_web_view_load_bytes(view, document, "text/html", "UTF-8", *argv[1] ? argv[1] : NULL);
    g_bytes_unref(document);
    g_timeout_add_seconds(15, expired, NULL);
    gtk_main();
    return status;
}
int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], MINE_WEB_SESSION_ARGUMENT))
        return mine_web_session_main(argc, argv);
    int completion = (argc == 5 || argc==6) && !strcmp(argv[4], MINE_RENDER_RESULT_ARGUMENT);
    uint32_t options=argc==6 ? (uint32_t)strtoul(argv[5],NULL,10) : 0;
    int result = renderMain(completion ? 4 : argc, argv,options);
    return completion ? mine_render_complete(result) : result;
}
