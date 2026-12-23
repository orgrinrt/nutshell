# lib.nut - the modules nutshell provides.
#
# One module per line: the name a `use` writes, then the file.
# Read before any module is loaded, so it stays a format that needs
# no parser: the TOML one is itself a module.

api                      lib/api.sh
array                    lib/array.sh
attr                     lib/attr.sh
bench                    lib/bench.sh
check-runner             lib/check-runner.sh
checkcache               lib/checkcache.sh
cli                      lib/cli.sh
color                    lib/color.sh
deps                     lib/deps.sh
deps::config             lib/deps/config.sh          internal
deps::pins               lib/deps/pins.sh
deps::probe              lib/deps/probe.sh           internal
deps::state              lib/deps/state.sh           internal
deps::variants           lib/deps/variants.sh        internal
extern                   lib/extern.sh
extern::refs             lib/extern/refs.sh          internal
extern::store            lib/extern/store.sh         internal
fs                       lib/fs.sh
fs::impl::perl_stat      lib/fs/impl/perl_stat.sh     internal
fs::impl::stat_bsd       lib/fs/impl/stat_bsd.sh      internal
fs::impl::stat_gnu       lib/fs/impl/stat_gnu.sh      internal
git                      lib/git.sh
hash                     lib/hash.sh
inuse                    lib/inuse.sh
http                     lib/http.sh
http::curl               lib/http/curl.sh            internal
http::download           lib/http/download.sh        internal
http::opts               lib/http/opts.sh            internal
http::retry              lib/http/retry.sh           internal
http::wget               lib/http/wget.sh            internal
key                      lib/key.sh
json                     lib/json.sh
json::build              lib/json/build.sh           internal
json::query              lib/json/query.sh           internal
json::utf8               lib/json/utf8.sh            internal
json::impl::bash         lib/json/impl/bash.sh        internal
json::impl::bash_parse   lib/json/impl/bash_parse.sh  internal
json::impl::jq           lib/json/impl/jq.sh          internal
json::impl::perl         lib/json/impl/perl.sh        internal
json::impl::python       lib/json/impl/python.sh      internal
log                      lib/log.sh
#[shell(bash4)]
#[feature(bash)]
list                     lib/list.bash.sh
list                     lib/list.sh
#[shell(bash4)]
#[feature(bash)]
map                      lib/map.bash.sh
map                      lib/map.sh
lower::scan              lib/lower/scan.sh          internal
modgraph                 lib/modgraph.sh
modgraph::cache          lib/modgraph/cache.sh       internal
modgraph::scan           lib/modgraph/scan.sh        internal
nutshell                 nutshell.sh
os                       lib/os.sh
priv                     lib/priv.sh
proc                     lib/proc.sh
# Reads single keypresses, with sub-second timeouts, to tell escape from the
# start of an escape sequence and to drive a cursor through a menu. That needs
# `read -rsn1`, `read -rsn2 -t 0.1` and `read -t`, and POSIX `read` has none of
# `-s`, `-n` or `-t`: it reads a line, splits on `IFS`, and waits.
#
# Seven uses across the file, and the same wall `tui::key` hit in
# the-whole-shebang. A `dd bs=1` and `stty` version is a different program
# rather than this one converted, so it sits behind the gate.
#
# The line-based prompts in here are ordinary POSIX and could be split out as a
# floor module with the single-key ones left behind the gate, the way `map`,
# `list` and `string` are paired. Filed rather than done.
#[shell(bash4)]
#[feature(bash)]
prompt                   lib/prompt.sh
srcfile                  lib/srcfile.sh
shell                    lib/shell.sh
#[shell(bash4)]
#[feature(bash)]
string                   lib/string.sh
string                   lib/string.posix.sh
test                     lib/test.sh
text                     lib/text.sh
text::impl::awk_replace  lib/text/impl/awk_replace.sh internal
text::impl::combo::grep_sed lib/text/impl/combo/grep_sed.sh internal
text::impl::grep_match   lib/text/impl/grep_match.sh  internal
text::impl::perl_match   lib/text/impl/perl_match.sh  internal
text::impl::perl_replace lib/text/impl/perl_replace.sh internal
text::impl::sed_replace  lib/text/impl/sed_replace.sh internal
toml                     lib/toml.sh
toml::impl::awk_json     lib/toml/impl/awk_json.sh    internal
toml::impl::awk_tables   lib/toml/impl/awk_tables.sh  internal
toml::impl::bash         lib/toml/impl/bash.sh        internal
toml::impl::bash_lex     lib/toml/impl/bash_lex.sh    internal
toml::impl::bash_path    lib/toml/impl/bash_path.sh   internal
toml::impl::from_json    lib/toml/impl/from_json.sh   internal
toml::impl::left_out     lib/toml/impl/left_out.sh    internal
toml::impl::strict       lib/toml/impl/strict.sh      internal
toml::impl::taplo        lib/toml/impl/taplo.sh       internal
toml::impl::yq           lib/toml/impl/yq.sh          internal
toml::cache              lib/toml/cache.sh            internal
toml::emit               lib/toml/emit.sh             internal
toml::large              lib/toml/large.sh            internal
toml::json               lib/toml/json.sh
toml::write              lib/toml/write.sh
toml::reader             lib/toml/reader.sh
toml::find               lib/toml/find.sh
toml::refs               lib/toml/refs.sh
toml::rows               lib/toml/rows.sh
toml::comment            lib/toml/comment.sh
validate                 lib/validate.sh
validate::utf8           lib/validate/utf8.sh        internal
xdg                      lib/xdg.sh
