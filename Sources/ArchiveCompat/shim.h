// SPDX-License-Identifier: GPL-3.0-or-later
// The macOS SDK ships libarchive.tbd without its header. This is the subset
// of the public libarchive reader ABI used by FileArchive.
#pragma once

#include <sys/types.h>
#include <stdint.h>

struct archive;
struct archive_entry;

struct archive *archive_read_new(void);
int archive_read_support_filter_all(struct archive *);
int archive_read_support_format_all(struct archive *);
int archive_read_open_filename(struct archive *, const char *, size_t);
int archive_read_next_header(struct archive *, struct archive_entry **);
int archive_read_data_into_fd(struct archive *, int);
int archive_read_data_skip(struct archive *);
int archive_read_free(struct archive *);
const char *archive_error_string(struct archive *);
const char *archive_entry_pathname_utf8(struct archive_entry *);
const char *archive_entry_pathname(struct archive_entry *);
const char *archive_entry_hardlink(struct archive_entry *);
const char *archive_entry_symlink(struct archive_entry *);
mode_t archive_entry_filetype(struct archive_entry *);
mode_t archive_entry_perm(struct archive_entry *);
int64_t archive_entry_size(struct archive_entry *);

enum {
    BentoArchiveOK = 0,
    BentoArchiveEOF = 1
};
