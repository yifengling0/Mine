/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <termios.h>
#include <unistd.h>
#include <util.h>

#ifdef MINE_TEST_CURSES
typedef struct screen SCREEN;
typedef struct _win_st WINDOW;
typedef struct panel PANEL;
extern WINDOW *stdscr;
extern SCREEN *newterm(const char *, FILE *, FILE *);
extern void delscreen(SCREEN *);
extern int endwin(void);
extern int waddnstr(WINDOW *, const char *, int);
extern int waddnstr_v60(WINDOW *, const char *, int) __asm("_waddnstr$NCURSES60");
extern int wrefresh(WINDOW *);
extern WINDOW *newwin(int, int, int, int);
extern int delwin(WINDOW *);
extern PANEL *new_panel(WINDOW *);
extern int del_panel(PANEL *);
extern int hide_panel(PANEL *);
extern int show_panel(PANEL *);
extern int panel_hidden(const PANEL *);
extern PANEL *panel_above(const PANEL *);
extern PANEL *panel_below(const PANEL *);
extern WINDOW *panel_window(const PANEL *);
extern int top_panel(PANEL *);
extern int bottom_panel(PANEL *);
extern int move_panel(PANEL *, int, int);
extern int replace_panel(PANEL *, WINDOW *);
extern int set_panel_userptr(PANEL *, const void *);
extern const void *panel_userptr(const PANEL *);
extern void update_panels(void);
extern FILE *rl_instream, *rl_outstream;
extern char *readline(const char *);
extern void using_history(void);
extern void add_history(const char *);
extern void clear_history(void);
extern int history_base, history_length;

static int check_editline(void) {
    FILE *input = tmpfile(), *output = tmpfile();
    if (!input || !output)
        return 1;
    static const char data[] = "alpha beta\nsecond\n";
    if (fputs(data, input) == EOF || fseek(input, 0, SEEK_SET))
        return 2;
    rl_instream = input;
    rl_outstream = output;
    char *line = readline("");
    if (!line || strcmp(line, "alpha beta"))
        return 3;
    using_history();
    clear_history();
    add_history(line);
    free(line);
    line = readline("");
    if (!line || strcmp(line, "second"))
        return 4;
    add_history(line);
    free(line);
    if (history_length != 2 || history_base < 0 || readline(""))
        return 5;
    clear_history();
    return fclose(input) || fclose(output);
}

static int check_panels(void) {
    WINDOW *back = newwin(3, 8, 0, 0);
    WINDOW *front = newwin(3, 8, 1, 1);
    WINDOW *replacement = newwin(3, 8, 2, 2);
    if (!back || !front || !replacement)
        return 1;
    PANEL *lower = new_panel(back);
    PANEL *upper = new_panel(front);
    if (!lower || !upper || panel_above(lower) != upper || panel_below(upper) != lower)
        return 2;
    if (top_panel(lower) || panel_below(lower) != upper ||
        bottom_panel(lower) || panel_above(lower) != upper)
        return 3;
    if (set_panel_userptr(upper, lower) || hide_panel(upper) ||
        !panel_hidden(upper) || panel_above(lower))
        return 4;
    if (replace_panel(upper, replacement) || show_panel(upper) ||
        panel_hidden(upper) || panel_window(upper) != replacement ||
        panel_userptr(upper) != lower || move_panel(upper, 1, 2))
        return 5;
    update_panels();
    return del_panel(upper) || del_panel(lower) || delwin(replacement) ||
        delwin(front) || delwin(back);
}
#endif

static int check_lines(void) {
    FILE *first = tmpfile(), *second = tmpfile();
    const char data[] = {'a', 0, 'b', '\n', 'c'};
    if (!first || !second ||
        fwrite(data, 1, sizeof(data), first) != sizeof(data) ||
        fputs("separate\n", second) == EOF ||
        fseek(first, 0, SEEK_SET) || fseek(second, 0, SEEK_SET))
        return 1;
    size_t length = 0, other_length = 0;
    const char *line = fgetln(first, &length);
    const char *other = fgetln(second, &other_length);
    if (!line || length != 4 || memcmp(line, data, length) ||
        !other || other_length != 9 || memcmp(other, "separate\n", other_length))
        return 2;
    line = fgetln(first, &length);
    if (!line || length != 1 || line[0] != 'c' || fgetln(first, &length) || length)
        return 3;
    return fclose(first) || fclose(second);
}

int main(void)
{
    if (!iscntrl('\t') || iscntrl('A') || !isgraph('A') || isgraph(' '))
        return 1;
    if (strcmp(fmtcheck("x=%d", "%d"), "x=%d") || strcmp(fmtcheck("%s", "%d"), "%d"))
        return 2;
    struct termios terminal;
    if (tcgetattr(STDIN_FILENO, &terminal) || tcsetattr(STDIN_FILENO, TCSANOW, &terminal))
        return 3;
    if (tcflush(STDIN_FILENO, TCIFLUSH) || tcflush(STDIN_FILENO, TCOFLUSH) ||
        tcflush(STDIN_FILENO, TCIOFLUSH) || tcflow(STDIN_FILENO, TCOOFF) ||
        tcflow(STDIN_FILENO, TCOON) || tcflow(STDIN_FILENO, TCIOFF) ||
        tcflow(STDIN_FILENO, TCION) || tcdrain(STDIN_FILENO) || tcsendbreak(STDIN_FILENO, 0))
        return 4;
    if (tcflush(STDIN_FILENO, 0) != -1 || errno != EINVAL ||
        tcflow(STDIN_FILENO, 0) != -1 || errno != EINVAL ||
        tcdrain(-1) != -1 || errno != EBADF)
        return 5;
    struct winsize size = {34, 97, 970, 680};
    struct winsize actual = {0};
    char name[1024];
    int master, slave;
    cfmakeraw(&terminal);
    if (openpty(&master, &slave, name, &terminal, &size) || !name[0]) {
        perror("openpty");
        return 8;
    }
    if (ioctl(slave, TIOCGWINSZ, &actual) || memcmp(&size, &actual, sizeof(size)))
        return 9;
    char input = 0;
    if (write(master, "Z", 1) != 1 || read(slave, &input, 1) != 1 || input != 'Z')
        return 10;
    if (close(slave) || close(master))
        return 11;
    if (check_lines())
        return 12;
#ifdef MINE_TEST_CURSES
    if (check_editline())
        return 13;
    SCREEN *screen = newterm("xterm-256color", stdout, stdin);
    if (!screen || !stdscr)
        return 6;
    const int panels = check_panels();
    const int result = waddnstr(stdscr, "Mine terminal ", -1) ||
        waddnstr_v60(stdscr, "ABI60", -1) || wrefresh(stdscr);
    endwin();
    delscreen(screen);
    if (result)
        return 7;
    if (panels)
        return 11 + panels;
#endif
    return 0;
}
