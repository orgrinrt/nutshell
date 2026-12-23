# What `toml_to_json` costs on a large file

The workspace's task tracker reads about 4 MB of TOML per run. The conversion
cost about 1.2 s per MB, 17.7 s for the tracker's files against 1.2 s for the
python the tracker would stop using, and that is what kept the port blocked.

The question is where that time goes and how far down it comes, on the tracker's
own shape: thousands of `[[action]]` tables whose values are string keys and
notes of several hundred bytes with escapes in them. The targets were stated
before the first run and are `bench_target`s in `bench.sh`, so a run that misses
one fails: 4 MB under 2 s on the floor alone, and under 0.5 s where taplo is
present.

Cold and warm are separate arms because they are separate questions. Cold is a
process that has never seen the file's text; warm is one that finds what an
earlier process kept for it. The tracker runs warm nearly always and cold once
per edit.

## Before, 2026-11-23, runs `results/20261123080408` (1 MB) and `results/20261123094815` (4 MB)

Linux x86_64, bash 5.2.21, 4 cores, 3 starts per arm, best start. The 1 MB run
was taken at a load average of 4 to 5 and the 4 MB run at 5 to 9, this container
sharing its host: both are upper bounds, and the gaps below are far wider than
the load accounts for.

| per start | 1 MB ms | 4 MB ms |
|---|---|---|
| floor, cold | 9004 | 251123 |
| floor, warm | 1255 | 10729 |
| taplo, cold | 11311 | 302829 |
| taplo, warm | 1330 | 11508 |
| mikefarah yq, cold | 17192 | not run |
| mikefarah yq, warm | 1361 | not run |

Every target missed, the floor by 125 times and taplo by 600.

Where it went, each step measured rather than divided out:

- Three bytes cut off the front of the text with `${v#...}`, the byte order
  mark, 230 s of the 4 MB tool path. `${v#pattern}` is quadratic in the value's
  length in bash 5.2 whatever the pattern is, `${v#abc}` as much as a pattern of
  bytes no locale reads, and this one sat in front of every backend read.
- The tool's JSON parsed into a tree by the json module's bash parser and
  written back out, which is why taplo was slower than the floor it is there to
  beat.
- The floor's writer appending to one growing string, which copies the whole of
  it each time: 1.2 s of the 1 MB floor path, and worse above it.
- The guard for an integer past 64 bits, whose pattern had groups in it; glibc
  matches those through a submatch search, 2 s in 80 KB of text with a digest in
  it.
- The floor spelling out the key of every `key = value` and every header against
  the chance of an error message, a tenth of the parse.

**holds for:** this host only, bash 5.2.21, taplo 0.10.0, mikefarah yq 4.44.3,
`toml` as of 667adfd, files of this shape: no float, no date-time, no integer
near the 64-bit end.

## After, 2026-11-23, runs `results/20261123104306` (4 KB), `results/20261123104335` (1 MB) and `results/20261123104444` (4 MB)

Same host and bash, same arms, load average 1 to 3. The 4 KB case is the one
that sets `_TOML_JSON_LARGE`, the size from which a file takes the large path.

| per start | 4 KB | 1 MB before | 1 MB after | 4 MB before | 4 MB after |
|---|---|---|---|---|---|
| floor, cold | 46 | 9004 | 2890 | 251123 | 11080 |
| floor, warm | 25 | 1255 | 96 | 10729 | 363 |
| taplo, cold | 50 | 11311 | 292 | 302829 | 1421 |
| taplo, warm | 27 | 1330 | 95 | 11508 | 326 |
| mikefarah yq, cold | 57 | 17192 | 2759 | not run | not run |
| mikefarah yq, warm | 24 | 1361 | 99 | not run | not run |

At 4 KB the two routes are the same number, 46 ms against 50 ms, the start of
the process being 25 ms of either. Timed without the start, taplo's compact JSON
passes the floor at about 2 KB, 6 ms against 9 ms per conversion, and is three
times cheaper by 4 KB. So the threshold sits at 4096: from there the tool never
loses, and below it the tree route stands, where the process also keeps the tree
for whatever else it asks of the file.

Two of the four targets are met and two are missed:

- 4 MB on the floor, warm: 363 ms against 2000, met.
- 4 MB through taplo, warm: 326 ms against 500, met.
- 4 MB on the floor, cold: 11080 ms against 2000, missed. The parse is 11 s of
  it, 2.7 µs per byte of TOML read in bash, and the write 1.5 s. Meeting 2 s
  cold with no tool at all means another reader, not a faster version of this
  one.
- 4 MB through taplo, cold: 1421 ms against 500, missed. taplo itself is 660 ms
  of it, the compaction 230 ms, the write of the kept JSON 190 ms and the start
  of the process 250 ms. Under 500 ms would need taplo to print compact JSON,
  which it has no flag for.

mikefarah yq stays out of the large-file path and off the 4 MB arms: it reads
1 MB in 2.8 s where taplo takes 0.29 s, and a 4 MB start would run for minutes.

## After the review fixes, 2026-11-23, runs `results/20261123110647` (4 KB), `results/20261123110715` (1 MB) and `results/20261123110824` (4 MB)

Same host, load average under 1. The wide-integer check, the text-keyed floor
parse and the kept JSON's header changed; the numbers did not move beyond the
noise, and the two met targets and the two missed ones stand.

| per start | 4 KB | 1 MB | 4 MB |
|---|---|---|---|
| floor, cold | 53 | 2689 | 10933 |
| floor, warm | 29 | 105 | 359 |
| taplo, cold | 58 | 345 | 1581 |
| taplo, warm | 28 | 91 | 355 |
| mikefarah yq, cold | 64 | 2799 | not run |
| mikefarah yq, warm | 27 | 99 | not run |

## The tracker itself: a spike, with no standing

**This section is an ad-hoc spike and not a bench result.** It was timed by a
throwaway loop over the workspace's own lane files, which move, and left no
record in `results/`; the commit message of 68b2be1 repeats its figures, and
they stand there with no more weight than this. The bench arms above are the
numbers to quote. What the spike showed, for what it is worth:

The 54 lane files of `.shared/scripts/life`, 4.3 MB of TOML into 4.3 MB of JSON,
converted one after another in one process, taplo present, measured outside this
bench because the files are the workspace's own and move:

| | s |
|---|---|
| before | 18.0 |
| after, cold | 11.4 |
| after, warm | 1.0 |
| after, cold, no tool at all | 12.0 |

The python it would replace takes 1.2 s, so the warm run is what unblocks the
port, and the first run after an edit of a lane file is the cold one.

Cold stays at 11 s because 12 of the 54 files hold a float: taplo rewrites a
float's spelling, so a file holding one is the floor's to read, and those twelve
include the two largest. 30 files take the tool route, and 12 are under 4 KB and
take the tree route.

**holds for:** this host only, bash 5.2.21, taplo 0.10.0, mikefarah yq 4.44.3,
`toml` as of this commit, files of this shape. A file holding a float, a
date-time, an integer past 64 bits, a `null` or a key with a separator in it is
the floor's whatever its size, so the taplo arms do not describe it.

## Written by awk, 23 December 2026

A large file no longer goes to a reader of TOML and back: `awk_json.sh` writes the
JSON as it reads the text. Before are the runs `results/20261223140825` to
`20261223140910`, this same bench over the commit the work began on, where the arm
that hides taplo and yq is the bash reader as well; after are `20261223140621` to
`20261223140823`. The machine was running other work through both, at a load of
about 2 on 4 cores, so the ratios are worth more than the milliseconds. The best of
three starts, and the worst:

| per start, cold, ms | before, taplo here | before, no tool | after |
|---|---|---|---|
| 1 KB | 112 to 134 | 63 to 67 | 56 to 64 |
| 2 KB | 132 to 149 | 63 to 75 | 58 to 60 |
| 4 KB | 122 to 143 | 75 to 90 | 55 to 66 |
| 1 MB | 579 to 602 | 4043 to 4518 | 257 to 415 |
| 4 MB | 1581, November | 10933, November | 1022 to 1168 |
| one line of 900 KB | 198610, by hand, one start | not run | 590 to 667 |
| one string of 300000 escapes | 552 to 624, by hand | not run | 531 to 632 |

The runs `20261223122855` to `20261223123040` are of the same day and an earlier
state of the program, whose time on a string of many escapes grew with the square of
it: 31 s for the last row, by hand.

With no tool the reader in bash is level with awk up to 2 KB, 48 to 54 ms against 55
to 81 at 1 KB, and behind it from 4.

What moved it:

- taplo's time on one line grows with the square of its length, 0.2 s at 42 KB and
  0.9 s at 86, by itself. awk's grows with it.
- A file with a float, a date or a wide integer in it was the floor's whatever its
  size, since taplo respells them. awk writes them as they stand, so such a file
  costs what any other does.
- With taplo or yq there, a file of 1 to 4 KB paid for finding the tool, asking its
  version and reading its JSON into a tree. The path of a large file begins at 1 KB
  now and not at 4.

The 4 MB targets are missed, 1022 ms cold against 500 and 506 warm against 500, and
the floor's 2 s by far, as it was. On its own awk takes 0.5 s of the cold run; the
rest is bash holding a text of 4 MB, read, compared with the kept one and printed,
which is what a warm start costs as well.

**holds for:** this host only, bash 5.2.21, mawk 1.3.4, taplo 0.10.0, files of these
shapes, a machine under load. gawk, busybox awk and the awk of macOS are not shown.
