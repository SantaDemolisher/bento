# Graph Report - Bento  (2026-11-26)

## Corpus Check
- cluster-only mode — file stats not available

## Summary
- 281 nodes · 333 edges · 15 communities (13 shown, 2 thin omitted)
- Extraction: 100% EXTRACTED · 0% INFERRED · 0% AMBIGUOUS
- Token cost: 0 input · 0 output

## Graph Freshness
- Built from commit: `e34dff55`
- Run `git rev-parse HEAD` and compare to check if the graph is stale.
- Run `graphify update .` after code changes (no API cost).

## Community Hubs (Navigation)
- release
- compatibility
- env
- env
- cgif_raw.c
- cgif.h
- st_gifconfig
- close-unanswered
- attributes
- attributes
- updates
- True
- contact_links
- FUNDING.yml

## God Nodes (most connected - your core abstractions)
1. `env` - 14 edges
2. `st_gifconfig` - 12 edges
3. `st_cgif_rgb_config` - 10 edges
4. `release` - 10 edges
5. `with` - 10 edges
6. `cgif_raw_addframe()` - 9 edges
7. `st_frameconfig` - 8 edges
8. `publish` - 8 edges
9. `env` - 8 edges
10. `st_cgif_rgb_frameconfig` - 7 edges

## Surprising Connections (you probably didn't know these)
- `cgif_raw_addframe()` --references--> `CGIFRaw_FrameConfig`  [EXTRACTED]
  Sources/RecorderGIFCodec/vendor/cgif/cgif_raw.c → Sources/RecorderGIFCodec/vendor/cgif/cgif_raw.h
- `writeDummyBytes()` --references--> `cgif_write_fn`  [EXTRACTED]
  Sources/RecorderGIFCodec/vendor/cgif/cgif_raw.c → Sources/RecorderGIFCodec/vendor/cgif/cgif.h
- `cgif_raw_addframe()` --references--> `cgif_result`  [EXTRACTED]
  Sources/RecorderGIFCodec/vendor/cgif/cgif_raw.c → Sources/RecorderGIFCodec/vendor/cgif/cgif.h
- `cgif_raw_addframe()` --references--> `CGIFRaw`  [EXTRACTED]
  Sources/RecorderGIFCodec/vendor/cgif/cgif_raw.c → Sources/RecorderGIFCodec/vendor/cgif/cgif_raw.h
- `cgif_raw_close()` --references--> `cgif_result`  [EXTRACTED]
  Sources/RecorderGIFCodec/vendor/cgif/cgif_raw.c → Sources/RecorderGIFCodec/vendor/cgif/cgif.h

## Import Cycles
- None detected.

## Communities (15 total, 2 thin omitted)

### Community 0 - "release"
Cohesion: 0.06
Nodes (34): concurrency, cancel-in-progress, group, jobs, preflight, publish, release, name (+26 more)

### Community 1 - "compatibility"
Cohesion: 0.08
Nodes (28): name, runs-on, steps, timeout-minutes, env, name, runs-on, steps (+20 more)

### Community 2 - "env"
Cohesion: 0.07
Nodes (28): concurrency, cancel-in-progress, group, env, CONFIRM_DAYS, CONFIRM_LABEL, GH_REPO, GH_TOKEN (+20 more)

### Community 3 - "env"
Cohesion: 0.10
Nodes (27): COMMIT_SHA, GH_TOKEN, NOTARY_API_KEY_P8, NOTARY_ISSUER_ID, NOTARY_KEY_ID, NOTES_FILE, PRERELEASE, REQUIRE_NOTARIZATION (+19 more)

### Community 4 - "cgif_raw.c"
Cohesion: 0.17
Nodes (20): cgif_result, add_child(), calcInitCodeLen(), calcNextPower2Ex(), cgif_raw_addframe(), cgif_raw_close(), cgif_raw_newgif(), CGIFRaw (+12 more)

### Community 5 - "cgif.h"
Cohesion: 0.08
Nodes (23): CGIF, cgif_chan_fmt, CGIF_Config, CGIF_FrameConfig, CGIFrgb, CGIFrgb_Config, CGIFrgb_FrameConfig, st_cgif_rgb (+15 more)

### Community 6 - "st_gifconfig"
Cohesion: 0.10
Nodes (21): cgif_write_fn, st_cgif_rgb_config, attrFlags, genFlags, height, numLoops, path, pContext (+13 more)

### Community 7 - "close-unanswered"
Cohesion: 0.13
Nodes (20): if, name, runs-on, steps, timeout-minutes, MERGE_SHA, PR_NUMBER, TAG (+12 more)

### Community 8 - "attributes"
Cohesion: 0.12
Nodes (16): description, label, options, placeholder, value, body, attributes, id (+8 more)

### Community 9 - "attributes"
Cohesion: 0.13
Nodes (14): description, label, options, placeholder, value, body, attributes, id (+6 more)

### Community 10 - "updates"
Cohesion: 0.14
Nodes (13): patterns, update-types, prefix, all-dependencies, interval, time, updates, commit-message (+5 more)

### Community 11 - "True"
Cohesion: 0.22
Nodes (9): types, cron, True, pull_request_target, schedule, workflow_dispatch, workflow_run, types (+1 more)

### Community 12 - "contact_links"
Cohesion: 0.33
Nodes (5): blank_issues_enabled, contact_links, about, name, url

## Knowledge Gaps
- **30 isolated node(s):** `attrFlags`, `delay`, `fmtChan`, `genFlags`, `pImageData` (+25 more)
  These have ≤1 connection - possible missing edges. (Counts symbols only; 173 node(s) total have ≤1 connection when file, concept and rationale nodes are included.)
- **2 thin communities (<3 nodes) omitted from report** — run `graphify query` to explore isolated nodes.

## Suggested Questions
_Questions this graph is uniquely positioned to answer:_

- **Why does `jobs` connect `env` to `close-unanswered`?**
  _High betweenness centrality (0.024) - this node is a cross-community bridge._
- **What connects `attrFlags`, `delay`, `fmtChan` to the rest of the system?**
  _30 weakly-connected nodes found - possible documentation gaps or missing edges._
- **Should `release` be split into smaller, more focused modules?**
  _Cohesion score 0.06050420168067227 - nodes in this community are weakly interconnected._
- **Why does `st_gifconfig` connect `st_gifconfig` to `cgif.h`?**
  _High betweenness centrality (0.017) - this node is a cross-community bridge._
- **Should `compatibility` be split into smaller, more focused modules?**
  _Cohesion score 0.07881773399014778 - nodes in this community are weakly interconnected._
- **Why does `release` connect `release` to `env`?**
  _High betweenness centrality (0.017) - this node is a cross-community bridge._
- **Should `env` be split into smaller, more focused modules?**
  _Cohesion score 0.07389162561576355 - nodes in this community are weakly interconnected._