#!/usr/bin/env bash
# Tests for the toml backend layer: every backend reads every fixture of
# `tests/fixtures/toml/` to the same values, and the one picked is never the
# python `yq`.
#
# A backend is picked through `deps`, so each run is a script in a unit of its
# own whose `[deps.paths]` points `yq` and `taplo` at the tool under test or at
# a fake that cannot serve. The expected JSON is taplo's output on each fixture
# put through `jq -c`, written in here, the byte order mark cut first for
# `bom.toml`, since neither tool reads one. For `floats.toml` and
# `datetimes.toml` it is the canonical text `lib/toml.sh` names: a float as
# mikefarah yq's `to_string` gives it, which is the file's spelling, with the
# underscores and a leading `+` cut; a date-time as the file wrote it with the
# separator a `T` and `t` and `z` upper case, RFC 3339's spelling. taplo would
# give `1e3` as `1000.0`, `1.50` as `1.5` and `+00:00` as `Z`, and yq `3.0` as
# `3`, which is what these two fixtures are here to catch.

# `toml::impl::from_json` by name, since `toml` loads it on the first read of a
# tool's JSON and one test below calls its reader directly.
use deps test toml toml::impl::from_json

FIX="${NUTSHELL_ROOT}/tests/fixtures/toml"

# fixture <TAB> its JSON
_TB_JSON='aot_twice	{"p":[{"name":"a"},{"name":"b"}]}
array_of_tables	{"products":[{"name":"Hammer","sku":738594937},{},{"name":"Nail","sku":284758393}],"servers":[{"name":"alpha","opts":{"fast":true}},{"name":"beta"}]}
bom	{"title":"bom","next":2}
datetimes	{"sp":"1979-05-27T07:32:00Z","lt":"1979-05-27T07:32:00Z","of":"1979-05-27T07:32:00+00:00","fr":"1979-05-27T07:32:00.500Z","ld":"1979-05-27","lo":"07:32:00","ldt":"1979-05-27T07:32:00","s":"1979-05-27 07:32:00z"}
dotted_keys	{"fruit":{"apple":{"color":"red","size":3},"banana":"yellow"},"server":{"net":{"port":80,"host":"localhost"}}}
floats	{"a":3.0,"b":1e3,"d":1.50,"n":-0.0,"u":1000.5,"p":1.5,"e":6.626E-34,"q":[1.0,2],"i":3}
inline_table	{"i":{"x":1,"y":"two"},"n":{"a":{"b":1},"c":{"d":"e"}},"empty":{},"pts":[{"x":1},{"x":2}]}
ml_array	{"a":[1,2,3],"nested":[["x","y"],["z"]],"z":3}
ml_fold	{"folded":"The quick brown fox.","kept":"a\\\nb"}
ml_string	{"ml":"line one\nline \"two\" with \"\"quotes\"\"\n","lit":"raw \\n kept\n","after":1}
padded_header	{"sp":{"k":2},"outer":{"inner":{"k":5}}}
quoted_dot_key	{"quoted.dot":"root","site":{"google.com":true},"hosts":{"a.b":"dotted"}}
quoted_headers	{"quoted sect":{"k":1},"a":{"b.c":{"d":{"k":3}}},"lit sect":{"k":4}}
quoted_keys	{"quoted key":1,"lit key":2,"bare-key_1":3,"escAped":4}
types	{"i":1000,"h":255,"o":15,"neg":-3,"pi":7,"f":3.14,"fu":1000.5,"t":true,"dt":"1979-05-27T07:32:00Z","do":"1979-05-27T00:32:00.999-07:00"}'

# fixture <TAB> path <TAB> what `toml_get` prints, from the JSON above
_TB_GET='aot_twice	p.1.name	b
array_of_tables	products.2.sku	284758393
array_of_tables	servers.0.opts.fast	true
bom	title	bom
datetimes	sp	1979-05-27T07:32:00Z
datetimes	lt	1979-05-27T07:32:00Z
datetimes	of	1979-05-27T07:32:00+00:00
datetimes	fr	1979-05-27T07:32:00.500Z
datetimes	s	1979-05-27 07:32:00z
dotted_keys	fruit.apple.color	red
dotted_keys	server.net.port	80
floats	a	3.0
floats	b	1e3
floats	d	1.50
floats	n	-0.0
floats	u	1000.5
floats	p	1.5
floats	q.0	1.0
floats	i	3
inline_table	n.c.d	e
inline_table	pts.1.x	2
ml_array	nested.0.1	y
ml_array	a.2	3
ml_fold	folded	The quick brown fox.
padded_header	outer.inner.k	5
quoted_dot_key	"quoted.dot"	root
quoted_dot_key	site."google.com"	true
quoted_headers	a."b.c".d.k	3
quoted_keys	quoted key	1
types	h	255
types	fu	1000.5
types	do	1979-05-27T00:32:00.999-07:00'

# Fixtures the bash floor answers for a tool: mikefarah yq 4.44.3 panics on
# `array_of_tables.toml` and refuses a local date, a local time and a
# date-time joined by a space or a lower case `t`, and is asked only for a file of
# bare keys with a scalar or a one-line array each; taplo 0.10.0 rewrites every
# float and date-time, so `toml_to_json` takes a file holding one from the floor.
_TB_TOOL_FAILS='yq array_of_tables yq datetimes yq dotted_keys yq inline_table yq ml_array yq ml_fold
yq ml_string yq quoted_dot_key yq quoted_headers yq quoted_keys yq padded_header
taplo datetimes taplo floats taplo types'

# Files that are not TOML 1.0, each refused with rc 2 whoever reads: a key and a
# table defined twice, and integers one past the 64-bit range, which taplo
# 0.10.0 reads as 0 or as the wrapped value unless the floor is asked. The
# forms a tool takes and TOML refuses are in `toml_strict_test.sh`.
_TB_BAD='dup_key	a = 1\na = 2\n
table_twice	[t]\nx = 1\n[t]\ny = 2\n
wide_neg	b = -9223372036854775809\n
wide_hex	c = 0x8000000000000000\n'

# A tool that answers `--version` with a line, logs every other call, and fails
# it, so it can serve no file.
_tb_fake() {
    local file="$1" ver="$2" log="$3"
    {
        printf '#!/bin/sh\n'
        printf 'case "$*" in\n  *--version*) echo '"'"'%s'"'"' ;;\n' "$ver"
        printf '  *) echo "$*" >> "%s"; exit 1 ;;\nesac\n' "$log"
    } > "$file"
    chmod +x "$file"
}

# _tb_run <dir> <yq path> <taplo path> -> runs the reader script in a unit whose
# `[deps.paths]` names those two, and prints what it printed
_tb_run() {
    local d="$1"
    local n body
    mkdir -p "$d/sub" "$d/bad"
    while IFS=$'\t' read -r n body; do printf "$body" > "$d/bad/$n.toml"; done <<< "$_TB_BAD"
    printf '[deps.paths]\nyq = "%s"\ntaplo = "%s"\n' "$2" "$3" > "$d/nut.toml"
    cat > "$d/sub/s.sh" <<'EOF'
use toml toml::json
fix="$1" tmp="$(mktemp)"
for f in "$fix"/*.toml; do
    n="${f##*/}"; n="${n%.toml}"
    toml_to_json "$f" > "$tmp" 2>&1 || true
    printf 'json\t%s\t%s\n' "$n" "$(cat "$tmp")"
    printf 'from\t%s\t%s\n' "$n" "$_TOML_FROM"
done
while IFS=$'\t' read -r n p _; do
    toml_get "$fix/$n.toml" "$p" > "$tmp" 2>&1 || true
    printf 'get\t%s\t%s\t%s\n' "$n" "$p" "$(cat "$tmp")"
done <<< "$2"
for f in "$3"/*.toml; do
    n="${f##*/}"; rc=0
    toml_get "$f" a > /dev/null 2>&1 || rc=$?
    printf 'bad\t%s\t%s\n' "${n%.toml}" "$rc"
done
printf 'backend\t%s\n' "$_TOML_BACKEND"
EOF
    ( cd / && TMPDIR="$d" XDG_CACHE_HOME="$d/cache" "${NUTSHELL_ROOT}/bin/nutshell" "$d/sub/s.sh" "$FIX" "$_TB_GET" "$d/bad" 2>&1 )
}

# _tb_check <backend> <output> -> asserts the backend ran and read every fixture
# to the expected JSON and values, from its own JSON where the tool served
_tb_check() {
    local be="$1" out="$2" n j p v want_from
    assert_contains "$out" "backend	${be}"
    while IFS=$'\t' read -r n j; do
        assert_contains "$out" "json	${n}	${j}"
        want_from=json
        [[ "$be" == bash || " ${_TB_TOOL_FAILS//$'\n'/ } " == *" ${be} ${n} "* ]] && want_from=bash
        assert_contains "$out" "from	${n}	${want_from}"
    done <<< "$_TB_JSON"
    while IFS=$'\t' read -r n p v; do
        assert_contains "$out" "get	${n}	${p}	${v}"
    done <<< "$_TB_GET"
    while IFS=$'\t' read -r n _; do
        assert_contains "$out" "bad	${n}	2"
    done <<< "$_TB_BAD"
}

#[test]
it_reads_every_fixture_alike_through_mikefarah_yq() {
    [[ "$(deps_variant yq)" == mikefarah ]] && deps_can toml_read \
        || { skip "mikefarah yq absent: no yq that reads TOML here"; return 0; }
    local t; t="$(mktemp -d)"
    _tb_fake "$t/taplo" 'something 1.0' "$t/log"
    _tb_check yq "$(_tb_run "$t/u" "$(deps_path yq)" "$t/taplo")"
    rm -rf "$t"
}

#[test]
it_reads_every_fixture_alike_through_taplo() {
    deps_can toml_json_taplo || { skip "taplo absent: no taplo that prints TOML as json here"; return 0; }
    local t; t="$(mktemp -d)"
    _tb_fake "$t/yq" 'yq 0.0.0' "$t/log"
    _tb_check taplo "$(_tb_run "$t/u" "$t/yq" "$(deps_path taplo)")"
    rm -rf "$t"
}

#[test]
it_reads_every_fixture_alike_through_the_bash_floor() {
    local t; t="$(mktemp -d)"
    _tb_fake "$t/yq" 'yq 0.0.0' "$t/log"
    _tb_fake "$t/taplo" 'something 1.0' "$t/log"
    _tb_check bash "$(_tb_run "$t/u" "$t/yq" "$t/taplo")"
    rm -rf "$t"
}

#[test]
it_never_reads_through_the_python_yq() {
    # The python `yq` is asked its version and nothing else, and the backend
    # is taplo where one serves, else the floor.
    local t out; t="$(mktemp -d)"
    _tb_fake "$t/yq" 'yq 0.0.0' "$t/yq.log"
    _tb_fake "$t/taplo" 'something 1.0' "$t/taplo.log"
    out="$(_tb_run "$t/u" "$t/yq" "$t/taplo")"
    assert_contains "$out" "backend	bash"
    assert_eq "$(cat "$t/yq.log" 2>/dev/null)" ""
    if deps_can toml_json_taplo; then
        out="$(_tb_run "$t/v" "$t/yq" "$(deps_path taplo)")"
        assert_contains "$out" "backend	taplo"
        assert_eq "$(cat "$t/yq.log" 2>/dev/null)" ""
    fi
    rm -rf "$t"
}

#[test]
it_reads_a_file_again_once_it_changed() {
    # The JSON is kept for the life of the process, so an edit has to be seen.
    local d; d="$(mktemp -d)"
    printf 'a = 1\n' > "$d/t.toml"
    toml_get "$d/t.toml" a > "$d/o1"
    printf 'a = 2\n' > "$d/t.toml"
    toml_get "$d/t.toml" a > "$d/o2"
    assert_eq "$(cat "$d/o1")/$(cat "$d/o2")" "1/2"
    rm -rf "$d"
}

#[test]
it_reads_a_tools_json_through_the_json_parser() {
    # The tool's JSON is read by json's parser, so an escape JSON has and TOML
    # has not, `\/` or a surrogate pair, is a value rather than a refusal. The
    # expected text is jq's decoding of the same string.
    _toml_json_tree t '{"a":{"s":"x\/y 😀","n":[1,2.5]}}'
    assert_eq "$?" "0"
    assert_eq "${_TOML_V[R${_TOML_US}a${_TOML_US}s]}" "x/y 😀"
    assert_eq "${_TOML_T[R${_TOML_US}a${_TOML_US}n${_TOML_US}0]}" "int"
    assert_eq "${_TOML_T[R${_TOML_US}a${_TOML_US}n${_TOML_US}1]}" "float"
    _toml_json_tree t '{"a":null}'
    assert_eq "$?" "2" "null has no TOML spelling"
    _toml_json_tree t '[1]'
    assert_eq "$?" "2" "a document that is not a table"
}

#[test]
it_picks_its_backend_from_pins_deps_reads_through_toml() {
    # deps reads its `[deps.paths]` pins through toml, and toml picks its
    # backend through deps, so the first toml read in a process may be deps
    # reading its own manifest. That read must not pick the backend before deps
    # has its pins: here both tools are pinned away and only the floor may
    # serve. And toml keeps one tree per process, so deps asked between two
    # reads must leave the next one answering from its own file.
    local d out; d="$(mktemp -d)"
    mkdir -p "$d/sub"
    printf '[deps.paths]\nyq = "%s"\ntaplo = "%s"\n' "$d/no-yq" "$d/no-taplo" > "$d/nut.toml"
    printf 'a = 1\n[t]\nb = "x"\n' > "$d/f.toml"
    cat > "$d/sub/s.sh" <<'EOS'
use toml deps
toml_get "$1" a > /dev/null
printf 'backend=%s\n' "$_TOML_BACKEND"
printf 'a=%s\n' "$(toml_get "$1" a)"
deps_has jq > /dev/null
printf 't.b=%s\n' "$(toml_get "$1" t.b)"
printf 'deps=%s\n' "$(toml_get "$2" deps.paths.yq)"
printf 'a=%s\n' "$(toml_get "$1" a)"
EOS
    out="$( cd / && XDG_CACHE_HOME="$d/cache" "${NUTSHELL_ROOT}/bin/nutshell" "$d/sub/s.sh" "$d/f.toml" "$d/nut.toml" 2>/dev/null )"
    assert_eq "$out" "backend=bash
a=1
t.b=x
deps=${d}/no-yq
a=1"
    rm -rf "$d"
}

# _tb_check_kept <output> -> every fixture answered as the JSON and values above
# give it, each from the floor's kept tree, and the files that are not TOML 1.0
# refused all the same
_tb_check_kept() {
    local out="$1" n j p v
    while IFS=$'\t' read -r n j; do
        assert_contains "$out" "json	${n}	${j}"
        assert_contains "$out" "from	${n}	bash"
    done <<< "$_TB_JSON"
    while IFS=$'\t' read -r n p v; do
        assert_contains "$out" "get	${n}	${p}	${v}"
    done <<< "$_TB_GET"
    while IFS=$'\t' read -r n _; do
        assert_contains "$out" "bad	${n}	2"
    done <<< "$_TB_BAD"
}

#[test]
it_answers_every_fixture_alike_from_the_trees_the_floor_kept_where_a_tool_is_picked() {
    # N1 holds across the cache: the floor runs first and keeps a tree for each
    # fixture, then a process whose backend is the tool reads the same files
    # and every answer is the one the tool gives in the tests above.
    local t be; t="$(mktemp -d)"
    _tb_fake "$t/yq" 'yq 0.0.0' "$t/log"
    _tb_fake "$t/taplo" 'something 1.0' "$t/log"
    _tb_run "$t/u" "$t/yq" "$t/taplo" > /dev/null
    for be in taplo yq; do
        if [[ "$be" == taplo ]]; then deps_can toml_json_taplo || continue
        else [[ "$(deps_variant yq)" == mikefarah ]] && deps_can toml_read || continue; fi
        if [[ "$be" == taplo ]]; then _tb_run "$t/u" "$t/yq" "$(deps_path taplo)" > "$t/out"
        else _tb_run "$t/u" "$(deps_path yq)" "$t/taplo" > "$t/out"
        fi
        _tb_check_kept "$(cat "$t/out")"
    done
    rm -rf "$t"
}
