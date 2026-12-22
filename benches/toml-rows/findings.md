# What one row of a large array of tables costs

A file of thousands of tables is asked for the one whose key is a value, and has
one field of it set. The whole-file ways are `toml_to_json` with jq and
`toml_set` by the row's index; `toml::rows` walks the lines and parses the one
row. awk over the lines is there as the price of a scan that knows how this one
file is spelled and nothing about TOML.

Linux x86_64, bash 5.2.21, 4 cores, taplo 0.10.0, 3 starts per arm, best start,
all on 2026-12-22. "4 MB" is the generated file of `toml-json/shape.sh`, which
taplo's JSON serves. "4 MB, a real one" is a tracker's own file of 3700 rows,
which no tool's reading serves, so bash reads it.

## Before: runs `20261222213931` and `20261222213934` (100 KB), `20261222213949` and `20261222214116` (4 MB), `20261222214349` and `20261222214507` (a real one)

| find a row, ms | 100 KB | 4 MB | 4 MB, a real one |
|---|---|---|---|
| the whole file as JSON, cold | 89 | 1836 | 12743 |
| the whole file as JSON, warm | 43 | 457 | 403 |
| awk over the lines | 4 | 7 | 5 |

| set a field, ms | 100 KB | 4 MB | 4 MB, a real one |
|---|---|---|---|
| toml_set by the row's index, cold | 480 | 15609 | 11550 |
| toml_set by the row's index, warm | 84 | 1935 | 1943 |
| awk over the lines | 3 | 15 | 11 |

Warm is the file's text as an earlier process left it, and every edit changes the
text, so a program that finds, sets and finds again pays the cold row.

## After: runs `20261222220359` and `20261222220404` (100 KB), `20261222220426` and `20261222220558` (4 MB), `20261222220722` and `20261222220853` (a real one)

| find a row, ms | 100 KB | 4 MB | 4 MB, a real one |
|---|---|---|---|
| the whole file as JSON, cold | 81 | 1844 | 15203 |
| the whole file as JSON, warm | 43 | 442 | 477 |
| awk over the lines | 4 | 5 | 5 |
| **toml_row_find** | 120 | 1025 | 1071 |

| set a field, ms | 100 KB | 4 MB | 4 MB, a real one |
|---|---|---|---|
| toml_set by the row's index, cold | 401 | 14388 | 14613 |
| toml_set by the row's index, warm | 126 | 2322 | 1958 |
| awk over the lines | 5 | 15 | 12 |
| **toml_row_set** | 183 | 1470 | 1356 |

Every arm of a case gave the same answer: the same index, and for the edit the
same bytes of the whole file.

- An edit of a large file is about ten times cheaper than a cold one by index,
  and cheaper than a warm one too, with no state kept between processes.
- A find in a large file bash has to read is fourteen times cheaper than the cold
  parse, and twice as cheap where taplo reads it. Against a warm one it is twice
  as dear: a program that only asks, of a file nobody edits, is better served by
  the JSON.
- At 100 KB a find by the whole file is the cheaper one, cold or warm. The walk
  pays for itself somewhere between the two sizes, which was not looked for.
- awk is two orders below all of it. It is also wrong on a file that spells a key
  another way or holds a header inside a string, which is what the rest pays for.

Two things in the walk were slow for reasons that show in no profile of the parse:
a line loop over every line, 1.1 s of the first version's 1.4, which grep now cuts
to the headers and the key's lines; and the file's text as a function's argument,
which bash saves again at every call made under it, a third of what was left.

**holds for:** this host only, bash 5.2.21, a row in the middle of the file, one
row that matches. A value many rows may hold, spelled with a backslash in each,
has each of them parsed.
