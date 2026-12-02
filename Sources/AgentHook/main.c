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
//   * never write to stdout or stderr (stdout would change what Claude does);
//   * finish in a few milliseconds and never wait long on Bento;
//   * plain libc only, so it starts as fast as a process can.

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

// MARK: Stdin

static void read_stdin(Buffer *payload) {
    char chunk[65536];
    size_t total = 0;
    for (;;) {
        ssize_t count = read(STDIN_FILENO, chunk, sizeof chunk);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        total += (size_t)count;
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

/// The top-level value of `key`, raw as it appears (a string keeps its
/// quotes and escapes), when it is a string or a literal; objects and arrays
/// are skipped. Strings are walked escape by escape, so a brace inside one
/// never changes the depth.
static int top_level_value(const Buffer *payload, const char *key, const char **out, size_t *count) {
    const char *d = payload->data;
    size_t n = payload->length, length = strlen(key), i = 0;
    int depth = 0, expect_key = 0;
    while (i < n) {
        char c = d[i];
        if (c == '"') {
            size_t s = ++i;
            while (i < n && d[i] != '"') i += d[i] == '\\' ? 2 : 1;
            if (i >= n) return 0;
            size_t e = i++;
            if (depth != 1 || !expect_key) continue;
            expect_key = 0;
            size_t j = i;
            while (j < n && (d[j] == ' ' || d[j] == '\t' || d[j] == '\n' || d[j] == '\r')) j++;
            if (j >= n || d[j] != ':') continue;
            j++;
            while (j < n && (d[j] == ' ' || d[j] == '\t' || d[j] == '\n' || d[j] == '\r')) j++;
            if (e - s != length || memcmp(d + s, key, length) != 0) continue;
            size_t k = j;
            if (k < n && d[k] == '"') {
                k++;
                while (k < n && d[k] != '"') k += d[k] == '\\' ? 2 : 1;
                if (k >= n) return 0;
                k++;
            } else {
                while (k < n && d[k] != ',' && d[k] != '}' && d[k] != ' ' && d[k] != '\n'
                       && d[k] != '{' && d[k] != '[') k++;
                if (k == j || (k < n && (d[k] == '{' || d[k] == '['))) return 0;
            }
            *out = d + j;
            *count = k - j;
            return 1;
        }
        if (c == '{' || c == '[') {
            depth++;
            expect_key = c == '{' && depth == 1;
        } else if (c == '}' || c == ']') {
            depth--;
        } else if (c == ',' && depth == 1) {
            expect_key = 1;
        }
        i++;
    }
    return 0;
}

/// What the spool keeps of an event: where the session stands, never what
/// was said or typed. Prompts, tool inputs and outputs, and replies stay out
/// of every file; only Bento's memory sees them, redacted.
static const char *const kSpoolFields[] = {
    "hook_event_name", "session_id", "transcript_path", "cwd", "tool_name", "tool_use_id",
    "agent_id", "agent_type", "notification_type", "permission_mode", "source", "reason",
    "is_interrupt", NULL,
};

static void append_payload_summary(Buffer *line, const Buffer *payload) {
    buffer_text(line, ",\"payload\":{");
    int first = 1;
    for (int i = 0; kSpoolFields[i]; i++) {
        const char *value;
        size_t count;
        if (!top_level_value(payload, kSpoolFields[i], &value, &count) || count > 4096) continue;
        if (!first) buffer_append(line, ",", 1);
        first = 0;
        buffer_cstring(line, kSpoolFields[i]);
        buffer_append(line, ":", 1);
        buffer_append(line, value, count);
    }
    buffer_append(line, "}", 1);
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
/// Bento listens but did not take the line in time.
static int send_line(int folder, const Buffer *line, const struct timeval *start) {
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;
    int on = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on);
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
        long left = SEND_BUDGET_MS - elapsed_ms(start);
        if (left <= 0) { close(fd); return -1; }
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
    close(fd);
    return 1;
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

/// The longest a session ever waits on this helper, from start to exit.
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
    signal(SIGALRM, on_alarm);
    signal(SIGPIPE, SIG_IGN);
    struct itimerval limit = {{0, 0}, {0, RUN_LIMIT_MS * 1000}};
    setitimer(ITIMER_REAL, &limit, NULL);
    // Nothing is ever printed: close both outputs.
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
    read_stdin(&payload);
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

    if (payload.length <= PAYLOAD_LIMIT && object) {
        buffer_text(&line, ",\"payload\":");
        append_payload_inline(&line, &payload);
    } else {
        // Cut on a character boundary, so the prefix stays valid UTF-8.
        size_t cut = payload.length < PREFIX_LIMIT ? payload.length : PREFIX_LIMIT;
        while (cut > 0 && cut < payload.length && ((unsigned char)payload.data[cut] & 0xC0) == 0x80) cut--;
        buffer_text(&line, ",\"payload_prefix\":");
        buffer_string(&line, payload.data, cut);
    }
    buffer_text(&line, "}\n");
    if (line.failed) return 0;

    // A payload cut short still opens with its top-level fields.
    size_t lead = 0;
    while (lead < payload.length && (payload.data[lead] == ' ' || payload.data[lead] == '\n'
                                     || payload.data[lead] == '\r' || payload.data[lead] == '\t')) lead++;
    if (send_line(folder, &line, &start) != 0 || lead == payload.length || payload.data[lead] != '{') return 0;
    // Bento is away: spool only where the session stands.
    line.length = head;
    append_payload_summary(&line, &payload);
    buffer_text(&line, "}\n");
    if (!line.failed) spool_line(folder, &line);
    return 0;
}
