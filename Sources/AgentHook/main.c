// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Bento contributors

// bento-agent-hook: the command Claude Code runs for each hook event once the
// person installs Bento's hooks. It reads the event's JSON from stdin, adds
// where the session runs (terminal, tab, tmux pane, process chain, tty, git
// branch) and hands one line to Bento over a Unix socket beside this file.
// When Bento is not running, the line goes to a small capped spool instead.
//
// Rules this file keeps, because a hook runs inside someone's agent session:
//   * exit 0 every time, whatever happens;
//   * never write to stderr, and to stdout only the one case below (stdout
//     changes what Claude does);
//   * finish in a few milliseconds and never wait long on Bento, but for the
//     same case;
//   * plain libc only, so it starts as fast as a process can.
//
// The one case is a question: Claude Code asks the person something with
// AskUserQuestion, and Bento may answer it. Claude Code's own prompt stays up
// meanwhile and the first answer wins. The helper waits only once Bento says,
// within two seconds, that it holds the question; otherwise, and whenever
// Bento lets go, quits, takes too long or sends anything but one whole reply
// line, it exits having printed nothing and the normal prompt carries on.

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#define SOCKET_NAME "hook.sock"
#define SPOOL_NAME "spool.jsonl"
#define SPOOL_OLD_NAME "spool.old.jsonl"
/// A payload past this size is sent as a prefix: the fields Bento needs come
/// first, and a huge Write body is never worth shipping.
#define PAYLOAD_LIMIT (256 * 1024)
#define PREFIX_LIMIT (8 * 1024)
/// Stdin past this is read and dropped so Claude never sees a broken pipe.
#define DRAIN_LIMIT (64 * 1024 * 1024)
#define SPOOL_LIMIT (512 * 1024)
#define SEND_BUDGET_MS 40
#define CHAIN_LIMIT 10
/// The longest a held question waits, and the longest the reply may be.
#define HOLD_LIMIT_S 2
#define ANSWER_LIMIT_S (10 * 60)
#define REPLY_LIMIT (1024 * 1024)

/// Only these variables leave the process: enough to find the session's
/// window again, nothing personal.
static const char *const kEnvNames[] = {
    "TERM_PROGRAM", "TERM_PROGRAM_VERSION", "ITERM_SESSION_ID", "TERM_SESSION_ID",
    "TMUX", "TMUX_PANE", "__CFBundleIdentifier", "T3CODE_THREAD_ID",
    "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_PID", "CLAUDE_PROJECT_DIR", "VSCODE_PID",
    "VSCODE_GIT_IPC_HANDLE", "CURSOR_TRACE_ID", "WEZTERM_PANE", "KITTY_WINDOW_ID",
    "GHOSTTY_RESOURCES_DIR", "ZED_TERM", "WARP_IS_LOCAL_SHELL_SESSION", "ALACRITTY_WINDOW_ID",
    NULL,
};

// MARK: Growable buffer

typedef struct {
    char *data;
    size_t length;
    size_t capacity;
    int failed;
} Buffer;

static void buffer_reserve(Buffer *b, size_t extra) {
    if (b->failed) return;
    if (b->length + extra + 1 <= b->capacity) return;
    size_t capacity = b->capacity ? b->capacity : 4096;
    while (b->length + extra + 1 > capacity) capacity *= 2;
    char *grown = realloc(b->data, capacity);
    if (!grown) { b->failed = 1; return; }
    b->data = grown;
    b->capacity = capacity;
}

static void buffer_append(Buffer *b, const char *bytes, size_t count) {
    buffer_reserve(b, count);
    if (b->failed) return;
    memcpy(b->data + b->length, bytes, count);
    b->length += count;
    b->data[b->length] = 0;
}

static void buffer_text(Buffer *b, const char *text) { buffer_append(b, text, strlen(text)); }

/// A JSON string literal, quotes included. Bytes are copied as they are, so
/// UTF-8 stays UTF-8; control characters are escaped.
static void buffer_string(Buffer *b, const char *text, size_t count) {
    buffer_append(b, "\"", 1);
    for (size_t i = 0; i < count; i++) {
        unsigned char c = (unsigned char)text[i];
        char escaped[8];
        switch (c) {
        case '"': buffer_append(b, "\\\"", 2); break;
        case '\\': buffer_append(b, "\\\\", 2); break;
        case '\n': buffer_append(b, "\\n", 2); break;
        case '\r': buffer_append(b, "\\r", 2); break;
        case '\t': buffer_append(b, "\\t", 2); break;
        default:
            if (c < 0x20) {
                snprintf(escaped, sizeof escaped, "\\u%04x", c);
                buffer_append(b, escaped, 6);
            } else {
                buffer_append(b, (const char *)&text[i], 1);
            }
        }
    }
    buffer_append(b, "\"", 1);
}

static void buffer_cstring(Buffer *b, const char *text) { buffer_string(b, text, strlen(text)); }

// MARK: Fields

/// What the spool keeps of an event: where the session stands, never what
/// was said or typed. Prompts, tool inputs and outputs, and replies stay out
/// of every file; only Bento's memory sees them, redacted.
static const char *const kSpoolFields[] = {
    "hook_event_name", "session_id", "transcript_path", "cwd", "tool_name", "tool_use_id",
    "agent_id", "agent_type", "notification_type", "permission_mode", "source", "reason",
    "is_interrupt", NULL,
};

#define FIELD_LIMIT 4096

/// Picks the allowlisted top-level fields out of the event as stdin streams
/// in, so a field after a huge tool input is still found. Strings are walked
/// escape by escape, so a brace inside one never changes the depth.
typedef struct {
    int depth, in_string, escaped, expect_key, mode, wanted, over, fields;
    /// Which of a question's two marks were seen: the event and the tool.
    int permission, question;
    char key[48];
    size_t key_length;
    char value[FIELD_LIMIT];
    size_t value_length;
    Buffer summary;
} Scanner;

enum { SCAN_NONE, SCAN_KEY, SCAN_COLON, SCAN_VALUE, SCAN_STRING, SCAN_LITERAL };

static void scanner_keep(Scanner *s, char c) {
    if (s->value_length < sizeof s->value) s->value[s->value_length++] = c; else s->over = 1;
}

static int scanner_is(const Scanner *s, const char *key, const char *value) {
    return strlen(key) == s->key_length && memcmp(key, s->key, s->key_length) == 0
        && strlen(value) == s->value_length && memcmp(value, s->value, s->value_length) == 0;
}

static void scanner_finish(Scanner *s) {
    s->mode = SCAN_NONE;
    if (!s->wanted || s->over || s->value_length == 0) return;
    if (scanner_is(s, "hook_event_name", "\"PermissionRequest\"")) s->permission = 1;
    if (scanner_is(s, "tool_name", "\"AskUserQuestion\"")) s->question = 1;
    buffer_append(&s->summary, s->fields++ ? "," : "{", 1);
    buffer_string(&s->summary, s->key, s->key_length);
    buffer_append(&s->summary, ":", 1);
    buffer_append(&s->summary, s->value, s->value_length);
}

static void scan(Scanner *s, const char *bytes, size_t count) {
    for (size_t i = 0; i < count; i++) {
        char c = bytes[i];
        int space = c == ' ' || c == '\t' || c == '\n' || c == '\r';
        switch (s->mode) {
        case SCAN_STRING:
            scanner_keep(s, c);
            if (s->escaped) s->escaped = 0;
            else if (c == '\\') s->escaped = 1;
            else if (c == '"') scanner_finish(s);
            continue;
        case SCAN_KEY:
            if (s->escaped) s->escaped = 0;
            else if (c == '\\') s->escaped = 1;
            else if (c == '"') {
                s->mode = SCAN_COLON;
                s->wanted = 0;
                for (int k = 0; kSpoolFields[k]; k++) {
                    if (strlen(kSpoolFields[k]) == s->key_length && memcmp(kSpoolFields[k], s->key, s->key_length) == 0) {
                        s->wanted = 1;
                    }
                }
                continue;
            }
            if (s->key_length < sizeof s->key) s->key[s->key_length++] = c;
            continue;
        case SCAN_COLON:
            if (c == ':') s->mode = SCAN_VALUE;
            continue;
        case SCAN_VALUE:
            if (space) continue;
            s->value_length = 0;
            s->over = 0;
            if (c == '"') {
                s->mode = SCAN_STRING;
                scanner_keep(s, c);
                continue;
            }
            if (c != '{' && c != '[') {
                s->mode = SCAN_LITERAL;
                scanner_keep(s, c);
                continue;
            }
            s->mode = SCAN_NONE;
            break;
        case SCAN_LITERAL:
            if (!space && c != ',' && c != '}' && c != ']') {
                scanner_keep(s, c);
                continue;
            }
            scanner_finish(s);
            break;
        default:
            break;
        }
        if (s->in_string) {
            if (s->escaped) s->escaped = 0;
            else if (c == '\\') s->escaped = 1;
            else if (c == '"') s->in_string = 0;
        } else if (c == '"') {
            if (s->depth == 1 && s->expect_key) {
                s->mode = SCAN_KEY;
                s->key_length = 0;
                s->expect_key = 0;
            } else {
                s->in_string = 1;
            }
        } else if (c == '{' || c == '[') {
            s->depth++;
            s->expect_key = c == '{' && s->depth == 1;
        } else if (c == '}' || c == ']') {
            s->depth--;
        } else if (c == ',' && s->depth == 1) {
            s->expect_key = 1;
        }
    }
}

// MARK: Stdin

static void set_timer(int seconds, int milliseconds) {
    struct itimerval limit = {{0, 0}, {seconds, milliseconds * 1000}};
    setitimer(ITIMER_REAL, &limit, NULL);
}

static void read_stdin(Buffer *payload, Scanner *scanner) {
    char chunk[65536];
    size_t total = 0;
    int asks = 0;
    for (;;) {
        ssize_t count = read(STDIN_FILENO, chunk, sizeof chunk);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        total += (size_t)count;
        scan(scanner, chunk, (size_t)count);
        // Claude Code's own prompt is up already, so a question may take longer.
        if (!asks && scanner->permission && scanner->question) {
            asks = 1;
            set_timer(HOLD_LIMIT_S, 0);
        }
        if (payload->length < PAYLOAD_LIMIT + PREFIX_LIMIT) buffer_append(payload, chunk, (size_t)count);
        if (total > DRAIN_LIMIT) break;
    }
}

/// Whether the payload looks like one JSON object, so it can be embedded as
/// it is. Anything else goes as an escaped prefix Bento reads leniently.
static int looks_like_object(const Buffer *payload) {
    size_t start = 0, end = payload->length;
    while (start < end && (payload->data[start] == ' ' || payload->data[start] == '\n'
                           || payload->data[start] == '\r' || payload->data[start] == '\t')) start++;
    while (end > start && (payload->data[end - 1] == ' ' || payload->data[end - 1] == '\n'
                           || payload->data[end - 1] == '\r' || payload->data[end - 1] == '\t')) end--;
    return end > start && payload->data[start] == '{' && payload->data[end - 1] == '}';
}

/// Valid JSON keeps its line breaks escaped inside strings, so any raw one is
/// whitespace and can become a space: the envelope stays one line.
static void append_payload_inline(Buffer *line, const Buffer *payload) {
    size_t start = line->length;
    buffer_append(line, payload->data, payload->length);
    if (line->failed) return;
    for (size_t i = start; i < line->length; i++) {
        if (line->data[i] == '\n' || line->data[i] == '\r') line->data[i] = ' ';
    }
}

// MARK: Process chain

static void append_chain(Buffer *line) {
    buffer_text(line, ",\"procs\":[");
    pid_t pid = getppid();
    for (int depth = 0; depth < CHAIN_LIMIT && pid > 1; depth++) {
        struct kinfo_proc info;
        size_t size = sizeof info;
        int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, pid};
        memset(&info, 0, sizeof info);
        if (sysctl(mib, 4, &info, &size, NULL, 0) != 0 || size == 0) break;
        char path[PROC_PIDPATHINFO_MAXSIZE];
        path[0] = 0;
        if (proc_pidpath(pid, path, sizeof path) <= 0) {
            strlcpy(path, info.kp_proc.p_comm, sizeof path);
        }
        pid_t parent = info.kp_eproc.e_ppid;
        char entry[64];
        if (depth > 0) buffer_append(line, ",", 1);
        snprintf(entry, sizeof entry, "{\"pid\":%d,\"ppid\":%d,\"path\":", (int)pid, (int)parent);
        buffer_text(line, entry);
        buffer_cstring(line, path);
        dev_t tty = info.kp_eproc.e_tdev;
        if (tty != NODEV && tty != 0) {
            const char *name = devname(tty, S_IFCHR);
            if (name && strcmp(name, "??") != 0) {
                buffer_text(line, ",\"tty\":");
                buffer_cstring(line, name);
            }
        }
        buffer_append(line, "}", 1);
        pid = parent;
    }
    buffer_append(line, "]", 1);
}

// MARK: Git

/// Reads at most `capacity - 1` bytes of a small file and trims the end.
static int read_small(const char *path, char *out, size_t capacity) {
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t count = read(fd, out, capacity - 1);
    close(fd);
    if (count <= 0) return 0;
    out[count] = 0;
    while (count > 0 && (out[count - 1] == '\n' || out[count - 1] == '\r' || out[count - 1] == ' ')) out[--count] = 0;
    return 1;
}

/// The checkout holding the working directory: its root, its branch (or a
/// short commit when detached) and whether it is a linked worktree.
static void append_git(Buffer *line, const char *cwd) {
    char dir[PATH_MAX];
    strlcpy(dir, cwd, sizeof dir);
    for (int depth = 0; depth < 64; depth++) {
        char dotgit[PATH_MAX];
        struct stat info;
        snprintf(dotgit, sizeof dotgit, "%s/.git", dir);
        if (stat(dotgit, &info) == 0) {
            char gitdir[PATH_MAX];
            int linked = 0;
            if (S_ISDIR(info.st_mode)) {
                strlcpy(gitdir, dotgit, sizeof gitdir);
            } else {
                char pointer[PATH_MAX];
                if (!read_small(dotgit, pointer, sizeof pointer) || strncmp(pointer, "gitdir: ", 8) != 0) return;
                const char *target = pointer + 8;
                if (target[0] == '/') strlcpy(gitdir, target, sizeof gitdir);
                else snprintf(gitdir, sizeof gitdir, "%s/%s", dir, target);
                linked = strstr(gitdir, "/worktrees/") != NULL;
            }
            char head_path[PATH_MAX], head[512];
            snprintf(head_path, sizeof head_path, "%s/HEAD", gitdir);
            buffer_text(line, ",\"git\":{\"root\":");
            buffer_cstring(line, dir);
            if (read_small(head_path, head, sizeof head)) {
                if (strncmp(head, "ref: refs/heads/", 16) == 0) {
                    buffer_text(line, ",\"branch\":");
                    buffer_cstring(line, head + 16);
                } else if (strlen(head) >= 7) {
                    buffer_text(line, ",\"commit\":");
                    buffer_string(line, head, 7);
                }
            }
            buffer_text(line, linked ? ",\"linked\":true}" : ",\"linked\":false}");
            return;
        }
        char *slash = strrchr(dir, '/');
        if (!slash || slash == dir) return;
        *slash = 0;
    }
}

// MARK: Delivery

static long elapsed_ms(const struct timeval *start) {
    struct timeval now;
    gettimeofday(&now, NULL);
    return (now.tv_sec - start->tv_sec) * 1000 + (now.tv_usec - start->tv_usec) / 1000;
}

/// 1 once the whole line reached Bento; 0 when nobody listens; -1 when
/// Bento listens but did not take the line in time. With `kept`, a sent
/// line's connection stays open there for the answer.
static int send_line(int folder, const Buffer *line, const struct timeval *start, int *kept) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
    // Room for the whole line, so it leaves in one write even while a busy Mac
    // keeps Bento from reading. By default only 8 KB would fit.
    int room = (int)line->length;
    setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &room, sizeof room);
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
    struct sockaddr_un address;
    memset(&address, 0, sizeof address);
    address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, SOCKET_NAME, sizeof address.sun_path);
    address.sun_len = (unsigned char)SUN_LEN(&address);
    // Relative to the folder, so a long home path never overflows sun_path.
    // The working directory was already read; this process ends right after.
    if (fchdir(folder) != 0) { close(fd); return 0; }
    if (connect(fd, (struct sockaddr *)&address, address.sun_len) != 0) {
        int reason = errno;
        if (reason != EINPROGRESS) { close(fd); return 0; }
    }
    size_t sent = 0;
    while (sent < line->length) {
        // A late start still gets its one try: it waits for nobody.
        long left = SEND_BUDGET_MS - elapsed_ms(start);
        if (left < 0) left = 0;
        struct pollfd ready = {fd, POLLOUT, 0};
        int polled = poll(&ready, 1, (int)left);
        if (polled < 0 && errno == EINTR) continue;
        if (polled <= 0) { close(fd); return -1; }
        if (ready.revents & (POLLERR | POLLHUP)) { close(fd); return sent ? -1 : 0; }
        ssize_t count = write(fd, line->data + sent, line->length - sent);
        if (count < 0) {
            if (errno == EAGAIN || errno == EINTR) continue;
            close(fd);
            return sent ? -1 : 0;
        }
        sent += (size_t)count;
    }
    if (kept) *kept = fd; else close(fd);
    return 1;
}

/// Waits on Bento for the person's answer and prints it. Bento first sends
/// 'W' to say it holds the question, which a busy Mac may delay a little. The
/// reply is one JSON line, printed only when all of it arrived, and 'K' tells
/// Bento it was. Every other end of the connection prints nothing.
static void await_answer(int fd, int output) {
    fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK);
    char held = 0;
    set_timer(HOLD_LIMIT_S, 0);
    if (read(fd, &held, 1) != 1 || held != 'W') return;
    set_timer(ANSWER_LIMIT_S, 0);
    Buffer reply = {0};
    char chunk[16384];
    while (reply.length == 0 || reply.data[reply.length - 1] != '\n') {
        ssize_t count = read(fd, chunk, sizeof chunk);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return;
        buffer_append(&reply, chunk, (size_t)count);
        if (reply.failed || reply.length > REPLY_LIMIT) return;
    }
    if (reply.length < 3 || reply.data[0] != '{' || reply.data[reply.length - 2] != '}') return;
    // Claude Code reads this at once; one that does not is not waited on.
    set_timer(2, 0);
    for (size_t sent = 0; sent < reply.length;) {
        ssize_t count = write(output, reply.data + sent, reply.length - sent);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return;
        sent += (size_t)count;
    }
    ssize_t ignored = write(fd, "K", 1);
    (void)ignored;
}

/// Keeps the newest events while Bento is away: past the limit, the spool
/// becomes the old one and a new spool starts.
static void spool_line(int folder, const Buffer *line) {
    if (line->length > SPOOL_LIMIT / 4) return;
    struct stat info;
    if (fstatat(folder, SPOOL_NAME, &info, 0) == 0 && info.st_size + (off_t)line->length > SPOOL_LIMIT) {
        renameat(folder, SPOOL_NAME, folder, SPOOL_OLD_NAME);
    }
    int fd = openat(folder, SPOOL_NAME, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) return;
    // One write per line keeps appends from two sessions from interleaving.
    ssize_t ignored = write(fd, line->data, line->length);
    (void)ignored;
    close(fd);
}

/// The longest a session ever waits on this helper, from start to exit,
/// unless Bento holds a question.
#define RUN_LIMIT_MS 150

static void on_alarm(int signal) {
    (void)signal;
    _exit(0);
}

int main(int argc, char **argv) {
    (void)argc;
    (void)argv;
    struct timeval start;
    gettimeofday(&start, NULL);
    // Whatever happens below, from reading stdin to the spool, the session
    // never waits longer than RUN_LIMIT_MS: the timer ends the helper with 0.
    // Claude Code ends a waiting one with SIGTERM when the turn is stopped.
    signal(SIGALRM, on_alarm);
    signal(SIGTERM, on_alarm);
    signal(SIGPIPE, SIG_IGN);
    set_timer(0, RUN_LIMIT_MS);
    // Nothing is printed but a question's answer, on this copy of stdout.
    int output = fcntl(STDOUT_FILENO, F_DUPFD_CLOEXEC, STDERR_FILENO + 1);
    int null = open("/dev/null", O_WRONLY | O_CLOEXEC);
    if (null >= 0) {
        dup2(null, STDOUT_FILENO);
        dup2(null, STDERR_FILENO);
        if (null > STDERR_FILENO) close(null);
    }

    char executable[PATH_MAX], resolved[PATH_MAX];
    uint32_t size = sizeof executable;
    if (_NSGetExecutablePath(executable, &size) != 0 || !realpath(executable, resolved)) return 0;
    char *slash = strrchr(resolved, '/');
    if (!slash) return 0;
    *slash = 0;
    int folder = open(resolved, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (folder < 0) return 0;

    Buffer payload = {0};
    static Scanner scanner;
    read_stdin(&payload, &scanner);
    if (scanner.fields) buffer_append(&scanner.summary, "}", 1);
    if (payload.failed || payload.length == 0) return 0;

    Buffer line = {0};
    char header[128];
    snprintf(header, sizeof header, "{\"v\":1,\"t\":%ld.%03d,\"pid\":%d",
             (long)start.tv_sec, (int)(start.tv_usec / 1000), (int)getpid());
    buffer_text(&line, header);

    char cwd[PATH_MAX];
    if (getcwd(cwd, sizeof cwd)) {
        buffer_text(&line, ",\"cwd\":");
        buffer_cstring(&line, cwd);
        append_git(&line, cwd);
    }

    buffer_text(&line, ",\"env\":{");
    int first = 1;
    for (int i = 0; kEnvNames[i]; i++) {
        const char *value = getenv(kEnvNames[i]);
        if (!value || !*value) continue;
        if (!first) buffer_append(&line, ",", 1);
        first = 0;
        buffer_cstring(&line, kEnvNames[i]);
        buffer_append(&line, ":", 1);
        buffer_string(&line, value, strnlen(value, 512));
    }
    buffer_append(&line, "}", 1);

    append_chain(&line);
    size_t head = line.length;
    int object = looks_like_object(&payload);

    int asks = 0;
    if (payload.length <= PAYLOAD_LIMIT && object) {
        asks = output >= 0 && scanner.permission && scanner.question;
        buffer_text(&line, ",\"payload\":");
        append_payload_inline(&line, &payload);
    } else if (scanner.fields && !scanner.summary.failed) {
        // Too big to send whole: where the session stands, from every field.
        buffer_text(&line, ",\"payload\":");
        buffer_append(&line, scanner.summary.data, scanner.summary.length);
    } else {
        // Cut on a character boundary, so the prefix stays valid UTF-8.
        size_t cut = payload.length < PREFIX_LIMIT ? payload.length : PREFIX_LIMIT;
        while (cut > 0 && cut < payload.length && ((unsigned char)payload.data[cut] & 0xC0) == 0x80) cut--;
        buffer_text(&line, ",\"payload_prefix\":");
        buffer_string(&line, payload.data, cut);
    }
    // Last, so Bento knows a waiting line without reading it.
    buffer_text(&line, asks ? ",\"waits\":true}\n" : "}\n");
    if (line.failed) return 0;

    int connection = -1;
    int sent = send_line(folder, &line, &start, asks ? &connection : NULL);
    if (connection >= 0) await_answer(connection, output);
    if (sent != 0 || !scanner.fields || scanner.summary.failed) return 0;
    // Bento is away: spool only where the session stands.
    line.length = head;
    buffer_text(&line, ",\"payload\":");
    buffer_append(&line, scanner.summary.data, scanner.summary.length);
    buffer_text(&line, "}\n");
    if (!line.failed) spool_line(folder, &line);
    return 0;
}
