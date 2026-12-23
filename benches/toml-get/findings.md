# What reading one key after another costs

`$(toml_get file key)` is how a value is mostly read, and a command substitution
is a process of its own. The reader it picked, the tree it made of the file and
the kept trees it checked were gone when it returned, so a script that reads
twenty keys paid for all of that twenty times. This bench prices twenty reads
of one key of nutshell's own manifest, 332 lines, in command substitutions, in
one shell, over two files in turn, and in twenty processes.

Linux x86_64, bash 5.2.21, 4 cores, 5 runs per arm, best run, load about 2.
Before is `results/20261223012038` (the reader in bash) and `20261223012112`
(taplo); after is `20261223014641` and
`20261223014659`, taken on a busier machine, as the first column shows. The runs
`20261223012120` and `20261223012134` are of the same change before a kept tree
was checked against the version its tool says.

| twenty reads, ms | bash, before | bash, after | taplo, before | taplo, after |
|---|---|---|---|---|
| command substitutions, cold | 291 | 331 | 1544 | 752 |
| command substitutions, warm | 222 | 273 | 1566 | 753 |
| one shell | 62 | 74 | 99 | 70 |
| one shell, two files in turn | 127 | 130 | 477 | 142 |
| twenty processes, warm | 547 | 699 | 1778 | 1094 |

- The tree made of taplo's JSON is now kept beside the one the reader in bash
  makes, so taplo runs once for a text and its JSON is parsed once. Warm was no
  faster than cold under taplo before, since nothing of its was kept.
- What is left of a read under taplo in a command substitution, about 37 ms, is
  mostly the pick: `deps` loads and finds the tool in each, and the tool says its
  version. It stays, so that a tool that is hidden, pinned elsewhere or upgraded
  is never answered for by what an earlier process kept. A script that reads many keys reads the first of them
  outside a command substitution, and the ones after it inherit the pick.
- Under the reader in bash nothing was to be won here. The later run is a fifth
  slower throughout and the earlier one level with before, so what was read held
  as text costs no more than the open descriptors it replaced.
