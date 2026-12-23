#!/usr/bin/env bash
# One answer for a file whichever reader the machine has: the reader in bash,
# taplo or mikefarah yq.
#
# A tool that takes a file TOML 1.0 refuses gave it a value where it was
# installed and a refusal where it was not. yq took a key and a table defined
# twice and some twenty other forms and lost a table with no key of its own, and
# taplo a table that was made twice in one of several ways. Every row is the status of the file and, where
# it is TOML, its JSON, written here and taken from no tool: 0 read, 2 refused.

use deps test

# status ~ file, its escapes `printf`'s ~ JSON
_TS_ROWS=$(cat <<'CASES'
0~[ a . b ]\nc = 1\n~{"a":{"b":{"c":1}}}
0~[[p]]\nx=1\n[[p]]\n[[p]]\nx=2\n~{"p":[{"x":1},{},{"x":2}]}
0~[[p]]\nx=1\n[p.q]\ny=1\n[[p]]\n[p.q]\ny=2\n~{"p":[{"x":1,"q":{"y":1}},{"q":{"y":2}}]}
0~[a]\nb.c = 1\n[a.b.d]\ne = 1\n~{"a":{"b":{"c":1,"d":{"e":1}}}}
0~\357\273\277a = 1\n~{"a":1}
0~\n~{}
0~a = "tab\there"\n~{"a":"tab\there"}
0~a = 1 # c\n~{"a":1}
0~a = 1979-05-27 07:32:00Z\n~{"a":"1979-05-27T07:32:00Z"}
0~a = 1979-05-27\n~{"a":"1979-05-27"}
0~a = 1979-05-27t07:32:00z\n~{"a":"1979-05-27T07:32:00Z"}
0~a = 1\r\n~{"a":1}
0~a = 1e999\n~{"a":1e999}
0~a = ["x", 1, true]\n~{"a":["x",1,true]}
2~"\\u0061" = 1\na = 2\n~
2~"a" = 1\na = 2\n~
0~[\x27C:\\n\x27]\nx = 1\n["C:\\n".sub]\ny = 2\n~{"C:\\n":{"x":1},"C:\n":{"sub":{"y":2}}}
2~\x27\\q\x27.a = 1\n"\\q".b = 2\n~
2~= 1\n~
2~[[a.b]]\n[a]\n[a]\nz=1\n~
2~[[a.b]]\n[a]\nb = 1\n~
2~[[a] ]\n~
2~[[a]\n~
2~[[a]]\n[a.b]\n[a.b]\n~
2~[[a]]\n[a]\n~
2~[[a]]\nb=1\n[a]\nc=1\n~
2~[]\n~
2~[a.]\n~
2~[a.b.c]\n[a.b]\n[a.b]\n~
2~[a.b]\n[[a]]\n~
2~[a.b]\n[a]\n[a]\n[a]\nq=1\n~
2~[a.b]\n[a]\n[a]\n~
2~[a.b]\n[a]\nx=1\n[a]\nx=2\n~
2~[a.b]\n[a]\nx=1\n[a]\ny=2\n~
2~[a.b]\nc=1\n[a]\nb=2\n~
2~[a\n~
2~[a] b = 1\n~
2~[a]\n[[a]]\n~
2~[a]\n[a.b]\n[a.b.c]\n[a.b]\nd=1\n~
2~[a]\n[a.b]\n[a]\n~
2~[a]\n[a]\n~
2~[a]\nb.c = 1\n[a.b]\nd = 1\n~
2~[a]\nb=1\n[a.b]\nc=1\n~
2~[a]\nc=1\n[[a]]\nb=1\n~
2~[a]\nx=1\n[a]\n~
2~[a]]\n~
2~[t.a]\nx=1\n[t]\na.b=1\n~
2~[t]\na.b.c=1\n[t.a]\nx=1\n~
2~[t]\na.b=1\n[t.a]\nx=1\n~
2~[t]\nx=1\n[t]\ny=2\n~
2~[t]\nx=[]\n[[t.x]]\n~
2~[t]\nx=[{a=1}]\n[t.x.b]\n~
2~[t]\nx=[{}]\n[[t.x]]\n~
2~[t]\nx={}\n[t.x]\n~
2~a = """a""""""\n~
2~a = """a"""b"""\n~
2~a = """x\n~
2~a = "\\e"\n~
2~a = "\\q"\n~
2~a = "\\u12"\n~
2~a = "\\ud800"\n~
2~a = "\\xe9"\n~
2~a = "x\ny"\n~
2~a = "x\n~
2~a = +0x1\n~
2~a = -0x1\n~
2~a = .5\n~
2~a = 01\n~
2~a = 07:32\n~
2~a = 0X1\n~
2~a = 0b2\n~
2~a = 0o8\n~
2~a = 1 b = 2\n~
2~a = 1.2.3\n~
2~a = 1.e5\n~
2~a = 1\na = 2\n~
2~a = 1\na.b = 2\n~
2~a = 1\rb = 2\n~
2~a = 1_\n~
2~a = 1__0\n~
2~a = 2021-01-01T00:00Z\n~
2~a = 5.\n~
2~a = 9223372036854775808\n~
2~a = True\n~
2~a = [1 2]\n~
2~a = [1,,2]\n~
2~a = [1,2\n~
2~a = []\n[[a]]\nb=1\n~
2~a = _1\n~
2~a = {\nb=1}\n~
2~a = {b = {c = 1}, b.d = 2}\n~
2~a = {b=1,b=2}\n~
2~a = {b=1,}\n~
2~a = {b=1}\n[a.c]\nd=1\n~
2~a = {b=1}\na.c = 2\n~
2~a = {}\n[a]\nb=1\n~
2~a =\n~
2~a b = 1\n~
2~a.b = 1\na.b = 2\n~
2~a.b.c = 1\n[a.b]\nd = 1\n~
2~a.b=1\n[a]\nx=1\n~
2~a=1\n[[a.b]]\n~
2~a=1\n[a.b]\n~
2~a={b={}}\n[a.b.c]\n~
2~a={b={}}\na.b.c=1\n~
2~a\n~
2~é = 1\n~
0~a = "\\u2028\\U0001F600é"\n~{"a":" 😀é"}
0~a = 0xFF\nb = 0o17\nc = 0b11\nd = 1_000\ne = +7\nf = -0\n~{"a":255,"b":15,"c":3,"d":1000,"e":7,"f":0}
0~[t]\nx = 'lit'\ny = "q\\"b"\nz = [ "a", 'b', 3 ]\n[t.u]\nk = true\n[[r]]\nid = "1"\n[r.s]\nv = 1\n[[r]]\nid = "2"\n[r.s]\nv = 2\n~{"t":{"x":"lit","y":"q\"b","z":["a","b",3],"u":{"k":true}},"r":[{"id":"1","s":{"v":1}},{"id":"2","s":{"v":2}}]}
0~a = "a#b" # c\nb = [] # d\nc = [1, 2,]\n~{"a":"a#b","b":[],"c":[1,2]}
0~a = 1.5\nb = 1e3\nc = -0.0\nd = 1_0.5\n~{"a":1.5,"b":1e3,"c":-0.0,"d":10.5}
0~"a b" = 1\n'c.d' = 2\n~{"a b":1,"c.d":2}
0~a = [\n  [1, 2],\n  [1, 2],\n]\n~{"a":[[1,2],[1,2]]}
0~[a.b]\nx = 1\n[a]\ny = 2\n[a.c]\nz = 3\n~{"a":{"b":{"x":1},"y":2,"c":{"z":3}}}
0~[r]\n[[r.s]]\nx = 1\n[[r.s]]\nx = 2\n~{"r":{"s":[{"x":1},{"x":2}]}}
2~[r]\ns = 1\n[[r.s]]\n~
2~[r]\ns = 1\n[r.s]\n~
2~[[r]]\ns = 1\n[r.s]\n~
2~[[r]]\n[r]\n~
2~[r.s]\n[[r]]\n~
0~a = """\nx\n[t]\n[t]\n"""\n~{"a":"x\n[t]\n[t]\n"}
0~a = "[t]"\nb = "]"\n[t] # [t]\n~{"a":"[t]","b":"]","t":{}}
0~a = 1 # é\nb = "é"\n~{"a":1,"b":"é"}
0~A = 1\na = 2\n~{"A":1,"a":2}
0~1 = 1\n-- = 2\n~{"1":1,"--":2}
2~a = "\\u12"\n~
2~a = 'x\n'\n~
0~[[a]]\n[b.c]\nx = 1\n~{"a":[{}],"b":{"c":{"x":1}}}
0~x = 1\n[a]\n[c]\ny = 1\n~{"x":1,"a":{},"c":{"y":1}}
2~[[a]]\nx.y = 1\n[a.x]\nz = 1\n~
2~[[a]]\nc = {a=1}\n[a.c]\nb = 2\n~
2~[[a]]\n[a.b.c]\n[[a.b]]\nx = 1\n~
2~[[a]]\na = [1]\n[[a.a]]\n~
2~[[a]]\nb = {a.b = 1, a.b.c = 2}\n~
2~[[a]]\nb = [{c = 1}, {c = 1, c = 2}]\n~
0~[[a]]\nb = {c = 1, d = {c = 1}}\n~{"a":[{"b":{"c":1,"d":{"c":1}}}]}
2~[p.q.r]\nx=1\n[p.q]\nd="""\n[[p]]\n"""\n[p.q]\nz=3\n~
2~[p.q.r]\nx=1\n[p.q]\nd=[\n[["p"]]\n]\n[p.q]\nz=3\n~
2~["a,b".c]\nx=1\n["a,b"]\ny=1\n["a,b"]\nz=1\n~
2~[a.b.c.d]\nx=1\n[a.b.c]\ny=2\n[["a.b"]]\n[a.b.c]\nz=3\n~
2~[a.b.c]\nx=1\n[a.b]\ny=1\n[["a]x"]]\n[a.b]\nz=3\n~
0~[a]\nb = """x"""" # """\n[c]\nd = '''\n[c]\n'''\n~{"a":{"b":"x\""},"c":{"d":"[c]\n"}}
0~a = """\r\nx\r\ny"""\r\nb = 1\r\n~{"a":"x\ny","b":1}
0~a = '''x\r\ny'''\r\n~{"a":"x\ny"}
0~a = """x \\\r\n  y"""\r\n~{"a":"x y"}
0~[a]\r\nb = "x"\r\n\r\n[c]\r\nd = [\r\n1,\r\n]\r\n~{"a":{"b":"x"},"c":{"d":[1]}}
0~[[a]]\nb = 1\n[a.0]\nb = 2\n~{"a":[{"b":1,"0":{"b":2}}]}
0~[[a]]\nb = 1\n[a.1]\nb = 2\n~{"a":[{"b":1,"1":{"b":2}}]}
0~[[a]]\nb = 1\n[[a.1]]\nb = 2\n~{"a":[{"b":1,"1":[{"b":2}]}]}
0~[a]\nb = 1\n[a.-1]\nb = 2\n~{"a":{"b":1,"-1":{"b":2}}}
0~a = """x"""""\nb = """"y"""\n~{"a":"x\"\"","b":"\"y"}
2~"q\\"k" = 1\n'q"k' = 2\n~
0~"q\\"k".a = 1\n["q\\"k".b]\nc = 1\n~{"q\"k":{"a":1,"b":{"c":1}}}
2~a = "x\001y"\n~
2~a = "x\177y"\n~
2~a = 'x\177y'\n~
2~a = """x\001\ny"""\n~
2~a = '''x\037\ny'''\n~
2~a = 1 # x\001\n~
2~# x\177\na = 1\n~
2~a = 1 # x\ry\n~
2~a = 1 # x\r\r\n~
2~a = "x"\r\r\n~
2~a = """x\ry"""\n~
2~a = '''x\r\r\ny'''\n~
2~a = 1\r~
2~\014a = 1\n~
2~a = "\377"\n~
2~a = 1 # \377\n~
2~a = "\303\050"\n~
2~a = "\303\n~
2~a = """\303\n\251"""\n~
2~a = "\355\240\200"\n~
2~a = "\300\257"\n~
2~a = "\364\220\200\200"\n~
0~a = "\303\251\344\270\255\360\237\230\200" # \303\251\n~{"a":"é中😀"}
2~a = 2021-13-01\n~
2~a = 2021-00-01\n~
2~a = 2021-01-00\n~
2~a = 2021-01-32\n~
2~a = 2021-04-31\n~
2~a = 2021-02-29\n~
2~a = 1900-02-29\n~
2~a = 2021-02-30T00:00:00Z\n~
0~a = 2020-02-29\nb = 2000-02-29\n~{"a":"2020-02-29","b":"2000-02-29"}
2~a = 25:00:00\n~
2~a = 24:00:00\n~
2~a = 12:60:00\n~
2~a = 12:00:61\n~
0~a = 08:09:08.5\nb = 23:59:59\n~{"a":"08:09:08.5","b":"23:59:59"}
0~a = 2016-12-31T23:59:60Z\n~{"a":"2016-12-31T23:59:60Z"}
2~a = 2021-01-01T24:00:00Z\n~
2~a = 2021-01-01T00:00:00+24:00\n~
2~a = 2021-01-01T00:00:00-01:60\n~
0~a = 2021-01-01T00:00:00-23:59\n~{"a":"2021-01-01T00:00:00-23:59"}
CASES
    )

# Rows a tool itself answers, by the file: with every file sent to the reader in
# bash the table would hold and no tool be of use.
_TS_SERVED=$(cat <<'CASES'
a = 1 # c\n
a = ["x", 1, true]\n
a = 1.5\nb = 1e3\nc = -0.0\nd = 1_0.5\n
[a.b]\nx = 1\n[a]\ny = 2\n[a.c]\nz = 3\n
[r]\nq = 0\n[[r.s]]\nx = 1\n[[r.s]]\nx = 2\n
a = "[t]"\nb = "]"\n[t] # [t]\nk = 1\n
CASES
    )

# _ts_run <tools to hide> -> a line a row under the backend that leaves, `status ~
# file ~ JSON`, then `from ~ <reader> ~ file` for each of the served ones, and the
# backend last
_ts_run() {
    local d; d="$(mktemp -d)"
    NUT_DEPS_HIDE="$1" XDG_CACHE_HOME="$d/cache" bash -c '. "$1/init" || exit 1
        use toml toml::json
        while IFS="~" read -r rc text json; do
            printf "$text" > "$2/f.toml"
            rc=0; toml_get "$2/f.toml" no-such-key >/dev/null 2>&1 || rc=$?
            [ "$rc" -eq 2 ] || rc=0
            json="$(toml_to_json "$2/f.toml" 2>/dev/null)"
            printf "%s~%s~%s\n" "$rc" "$text" "$json"
        done <<< "$3"
        while IFS= read -r text; do
            printf "$text" > "$2/served.toml"
            toml_get "$2/served.toml" no-such-key >/dev/null 2>&1
            printf "from~%s~%s\n" "$_TOML_FROM" "$text"
        done <<< "$4"
        printf "%s\n" "$_TOML_BACKEND"' _ "$NUTSHELL_ROOT" "$d" "$_TS_ROWS" "$_TS_SERVED"
    rm -rf "$d"
}

# _ts_check <backend> <tools to hide> -> every row as written under that backend
_ts_check() {
    local want got report="" i=0 line from=json
    [[ "$1" != bash ]] || from=bash
    local -a rows=()
    mapfile -t rows < <(_ts_run "$2")
    while IFS= read -r want; do
        got="${rows[i++]-}"
        [[ "$got" == "$want" ]] || report+="expected [$want], got [$got]"$'\n'
    done < <(printf '%s\n' "$_TS_ROWS"; while IFS= read -r line; do printf 'from~%s~%s\n' "$from" "$line"; done <<< "$_TS_SERVED"; printf '%s\n' "$1")
    assert_empty "$report" "rows that answer otherwise than written under $1"
}

#[test]
it_answers_every_file_as_written_with_the_reader_in_bash() { _ts_check bash "taplo yq"; }

#[test]
it_answers_every_file_as_written_with_taplo() {
    deps_can toml_json_taplo || { skip "no taplo that prints TOML as JSON here"; return 0; }
    _ts_check taplo yq
}

#[test]
it_answers_every_file_as_written_with_mikefarah_yq() {
    [[ "$(deps_variant yq)" == mikefarah ]] && deps_can toml_read \
        || { skip "no yq that reads TOML here"; return 0; }
    _ts_check yq taplo
}

# _ts_by_awk <directory> <count> -> what `_ts_answers` prints, by the way a large
# file takes to its JSON and with no reader behind it
_ts_by_awk() {
    XDG_CACHE_HOME="$1/cache.awk" bash -c '. "$1/init" || exit 1
        use toml toml::impl::awk_json
        for (( i = 0; i < $3; i++ )); do
            rc=0; IFS= read -r -d "" text < "$2/$i.toml"
            _toml_awk_json "${text#$'"'\\xef\\xbb\\xbf'"'}" || rc=2
            printf "%s %s %s\n" "$i" "$rc" "$_ta_json"
        done' _ "$NUTSHELL_ROOT" "$1" "$2"
}

#[test]
it_writes_every_file_as_written_by_the_way_of_a_large_file() {
    # The rows as files of their own, whatever their size.
    deps_has awk || { skip "no awk on this machine"; return 0; }
    local d i=0 rc text json report="" got; d="$(mktemp -d)"
    while IFS='~' read -r rc text json; do
        # shellcheck disable=SC2059
        printf "$text" > "$d/$i.toml"
        [[ "$text" != *'["C:\\n"'* ]] || { rc=2; json=""; }
        printf '%s %s %s\n' "$i" "$rc" "$json" >> "$d/want"
        i=$(( i + 1 ))
    done <<< "$_TS_ROWS"
    _ts_by_awk "$d" "$i" > "$d/got"
    # A bad file is left and not answered, and of what is TOML only the one with such
    # an escape in a key as may spell another is left.
    assert_empty "$(diff "$d/want" "$d/got")" "rows awk writes otherwise"
    rm -rf "$d"
}

#[test]
it_refuses_a_row_a_reader_gets_wrong() {
    local _TS_ROWS='0~a = 1\n~{"a":2}'
    assert_refused _ts_check bash "taplo yq"
}

# --- files nobody thought of ----------------------------------------------------

# _ts_generate <directory> <count> -> that many files of headers and keys put
# together at random, most of them making something twice
_ts_generate() {
    local i l k lines
    local -a names=(a b c a.b b.c a.b.c '"a"' "'b'" '"a.b"' 'a . b' '"a,b"' '"a]x"' '"a b".c'
        0 a.0 a.1 b.-1 '"a\"b"' "'a\"b'")
    local -a vals=(1 '"x"' true '[1, 2]' '[]' '{}' '{a = 1}' '{b.c = 1}' '{a = {b = 1}}' '[{a = 1}]' 1.5
        '"[a]"' "'#'" '"a\"b"' '{a = 1, a = 2}' '{a.b = 1, a.b.c = 2}' '"""x""""' '1_0'
        $'"""\n[a]\n[[a]]\n"""' $'\'\'\'\n[a.b]\n\'\'\'' $'[\n  [1],\n  ["[a]"], # [a]\n]')
    for (( i = 0; i < $2; i++ )); do
        # A third of them plain, which is what yq is asked for.
        local n=${#names[@]} v=${#vals[@]}
        local eol=$'\n'
        (( i % 3 )) || { n=6 v=5; }
        # And some as an editor on Windows leaves them.
        (( i % 7 )) || eol=$'\r\n'
        lines=$(( RANDOM % 7 + 1 ))
        for (( l = 0; l < lines; l++ )); do
            k="${names[RANDOM % n]}"
            case $(( RANDOM % 5 )) in
                0) printf '[%s]\n' "$k" ;;
                1) printf '[[%s]]\n' "$k" ;;
                2) printf '[%s]\n%s = %s\n' "$k" "${names[RANDOM % 4]}" "${vals[RANDOM % v]}" ;;
                *) printf '%s = %s\n' "$k" "${vals[RANDOM % v]}" ;;
            esac
        done > "$1/$i.toml"
        [[ "$eol" == $'\n' ]] || { lines="$(<"$1/$i.toml")"; printf '%s\r\n' "${lines//$'\n'/$'\r\n'}" > "$1/$i.toml"; }
    done
}

# _ts_answers <directory> <count> <tools to hide> -> what each file is read to
_ts_answers() {
    NUT_DEPS_HIDE="$3" XDG_CACHE_HOME="$1/cache.${3// /}" bash -c '. "$1/init" || exit 1
        use toml toml::json
        for (( i = 0; i < $3; i++ )); do
            rc=0; json="$(toml_to_json "$2/$i.toml" 2>/dev/null)" || rc=$?
            printf "%s %s %s\n" "$i" "$rc" "$json"
        done' _ "$NUTSHELL_ROOT" "$1" "$2"
}

#[test]
it_answers_generated_files_alike_with_every_reader() {
    local d tool hide i ran=0 seed="${NUT_TEST_SEED:-$RANDOM}"
    d="$(mktemp -d)"
    RANDOM="$seed"
    _ts_generate "$d" 120
    _ts_answers "$d" 120 "taplo yq" > "$d/bash"
    for tool in taplo yq; do
        case "$tool" in
            taplo) hide=yq; deps_can toml_json_taplo || continue ;;
            yq) hide=taplo; [[ "$(deps_variant yq)" == mikefarah ]] && deps_can toml_read || continue ;;
        esac
        ran=1
        _ts_answers "$d" 120 "$hide" > "$d/$tool"
        i="$(diff "$d/bash" "$d/$tool" | sed -n 's/^< \([0-9]*\) .*/\1/p' | head -n 1)"
        [[ -z "$i" ]] || fail "$tool reads this another way than bash, seed $seed:"$'\n'"$(cat "$d/$i.toml")"$'\n'"$(diff "$d/bash" "$d/$tool" | head -n 4)"
    done
    assert_ne "$(grep -c '^[0-9]* 0 ' "$d/bash")" "0" "some of them are TOML"
    # And what a large file is written by, which leaves what is no TOML.
    _ts_by_awk "$d" 120 > "$d/awk"
    i="$(diff "$d/bash" "$d/awk" | sed -n 's/^< \([0-9]*\) .*/\1/p' | head -n 1)"
    [[ -z "$i" ]] || fail "awk writes this another way than bash, seed $seed:"$'\n'"$(cat "$d/$i.toml")"$'\n'"$(diff "$d/bash" "$d/awk" | head -n 4)"
    rm -rf "$d"
    [[ "$ran" == 1 ]] || skip "neither taplo nor yq is here to compare"
}

#[test]
it_looks_at_a_long_line_in_a_time_that_grows_with_it() {
    # Each token was cut off the whole of the line, which copies what is left.
    local text t0
    text="a = [$(printf '1,%.0s' {1..150000})1]"
    text+=$'\n'"b = {$(printf 'k%s = "x\\"y", ' {1..20000})z = 1}"
    use toml toml::impl::strict
    t0="$SECONDS"
    assert_ok _toml_strict taplo "$text"
    assert_ok test "$(( SECONDS - t0 ))" -lt 10
    assert_fails _toml_strict taplo "${text%?}, z = 2}"
}
