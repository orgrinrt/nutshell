#!/usr/bin/env bash
# =============================================================================
# nutshell/lib/json/impl/perl.sh - JSON through perl
# =============================================================================
# Part of nutshell - Everything you need, in a nutshell.
# https://github.com/orgrinrt/nutshell
#
# One of three interchangeable backends behind `lib/json.sh`, which dispatches
# on `_JSON_IMPL`. Nothing here is called directly; the module's public
# functions pick a backend and forward.
#
# Sourced by json.sh when perl is present. All available backends are loaded
# rather than only the selected one, so a caller (or a test) can move
# `_JSON_IMPL` and get the implementation it named.
#
# The last resort of the three, and the one whose defaults fight the contract
# hardest. Three of them, each of which made this backend answer differently
# from the others:
#
#   - a hash has no order and its iteration order is randomised per process, so
#     `canonical` is not a nicety here, it is the only way two runs agree
#   - `encode_json` returns a character string, and printing it to a stream
#     with no encoding layer produced mojibake for anything outside ASCII
#   - a JSON boolean is an object that stringifies to 1 and the empty string,
#     so `true` came back as `1` and `false` as `0`
#
# One program, taking the operation and its arguments on argv.
# =============================================================================

# A guard of its own rather than `nut_once`, which reads `BASH_SOURCE` and uses
# `printf -v`. A file on the floor cannot ask a bash-only function whether it
# has been loaded: under a POSIX shell `nut_once` is not found, the `|| return
# 0` returns from the whole file, and the module then defines nothing while
# reporting success.
[ -n "${_NUTSHELL_JSON_IMPL_PERL_SH:-}" ] && return 0
_NUTSHELL_JSON_IMPL_PERL_SH=1

use deps

# _json_pl <operation> <document> <arguments...>
#
# The document goes in on stdin: as an argument the kernel caps it at about
# 128 KB, and a document past that came back as nothing.
_json_pl() {
    local op="$1" doc="$2" rc=0
    shift 2
    printf '%s' "$doc" | deps_run perl -MJSON::PP -e '
        use strict;
        use warnings;
        use B;

        # UTF-8 out. Without it a character string is written byte by byte and
        # anything outside ASCII arrives mangled. Not `:encoding(UTF-8)`, which
        # writes U+FFFF and its like as the text `\x{FFFF}`.
        binmode(STDOUT, ":utf8");

        # Two coders, because the two directions see different things. What
        # arrives on argv is UTF-8 bytes, so the decoder is told so and hands
        # back characters; the encoder then produces characters, which the
        # output layer encodes once. One coder for both double-encoded: `café`
        # came back as `cafÃ©`, the UTF-8 bytes read as latin-1 and encoded
        # again.
        my $in    = JSON::PP->new->utf8->allow_nonref;
        my $coder = JSON::PP->new->canonical->allow_nonref;

        my ($op, @args) = @ARGV;

        # The document, which comes on stdin, as the first argument.
        binmode(STDIN);
        unshift @args, do { local $/; my $text = <STDIN>; defined $text ? $text : "" };

        # A document that is not UTF-8 is not JSON. The decoder below refuses
        # most of them and takes a surrogate half and what is past U+10FFFF.
        if ($args[0] =~ /[^\x00-\x7f]/) {
            my $text = $args[0];
            exit 1 unless utf8::decode($text);
            exit 1 if $text =~ /[\x{D800}-\x{DFFF}]|[^\x{0}-\x{10FFFF}]/;
        }

        # A number comes out as the document wrote it, and perl prints the native
        # one it made, `1e3` as `1000`, and makes a string of one too long for
        # that. So where a text holds one it would respell, each number of it is
        # put in a string behind a mark that no string here begins with: a
        # character of the private use area, repeated until no argument has such
        # a run, with one written as an escape counted as the character. `text`
        # takes the quotes and the mark off again.
        my ($marked, $mark, $mark_bytes) = (0, "\x{E000}", "\xEE\x80\x80");
        my $odd = qr/[0-9][.eE]|[0-9]{16}|-0/;
        if ($op ne "valid" && grep { $_ =~ $odd } @args) {
            $marked = 1;
            (my $all = join "\n", @args) =~ s/\\u[eE]000/$mark_bytes/g;
            while (index($all, $mark_bytes) >= 0) { $mark .= $mark; $mark_bytes .= $mark_bytes; }
        }

        # Token by token, since a pattern over a whole string has a limit on how
        # many escapes it can hold. What is no number, or stands for a key, is left
        # for the decoder to refuse.
        sub mark {
            my ($t) = @_;
            return $t unless $marked;
            my $out = "";
            while ((pos($t) || 0) < length $t) {
                if ($t =~ /\G[^"0-9\-]+/gc) { $out .= $&; }
                elsif ($t =~ /\G"/gc) {
                    $out .= "\"";
                    $out .= $& while $t =~ /\G(?:[^"\\]+|\\.)/gcs;
                    return $t unless $t =~ /\G"/gc;
                    $out .= "\"";
                }
                elsif ($t =~ /\G-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?(?![0-9.eE+\-])(?!\s*:)/gc) {
                    $out .= "\"$mark_bytes$&\"";
                }
                else { $t =~ /\G[0-9\-][0-9.eE+\-]*/gc; $out .= $&; }
            }
            return $out;
        }
        sub is_marked { my ($v) = @_; return $marked && defined $v && !ref($v) && index($v, $mark) == 0; }

        # The JSON text of a value.
        sub text {
            my ($v) = @_;
            my $t = $coder->encode($v);
            $t =~ s/"\Q$mark\E([^"]*)"/$1/g if $marked;
            $t =~ s/\x7f/\\u007f/g;
            $t .= "\n" unless $t =~ /\n\z/;
            return $t;
        }

        # Walk a path, its segments joined by the unit separator. Returns (found, value) so an absent key is told
        # apart from one present and holding null, which the caller turns into
        # a status. Answering "null" for both is what the other two backends
        # were made to stop doing.
        sub walk {
            my ($data, $path) = @_;
            for my $part (grep { $_ ne "" } split /\x1f/, $path) {
                if (ref($data) eq "ARRAY") {
                    return (0, undef) unless $part =~ /^[0-9]+\z/ && $part < scalar(@$data);
                    $data = $data->[$part];
                } elsif (ref($data) eq "HASH") {
                    return (0, undef) unless exists $data->{$part};
                    $data = $data->{$part};
                } else {
                    return (0, undef);
                }
            }
            return (1, $data);
        }

        sub kind {
            my ($v) = @_;
            return "null"    unless defined $v;
            return "boolean" if JSON::PP::is_bool($v);
            return "object"  if ref($v) eq "HASH";
            return "array"   if ref($v) eq "ARRAY";
            return "number"  if is_marked($v);
            # Perl keeps what the decoder made a number apart from what it made a
            # string only in the flags of the scalar. Reading the text of the
            # value called the string `"1"` a number.
            my $f = B::svref_2object(\$v)->FLAGS;
            return "number"  if ($f & (B::SVp_IOK | B::SVp_NOK)) && !($f & B::SVp_POK);
            return "string";
        }

        # A string bare, and everything else as JSON text.
        sub emit {
            my ($v) = @_;
            print kind($v) eq "string" ? "$v\n" : text($v);
        }

        if ($op eq "valid") {
            eval { $in->decode($args[0]); 1 } or exit 1;
            exit 0;
        }

        my $data = eval { $in->decode(mark($args[0])) };
        exit 1 unless defined $data || !$@;
        exit 1 if $@;

        my $path = defined $args[1] ? $args[1] : "";
        # Keys came out of the decoder as characters, so the path has to be
        # characters too, or `é` on argv is two bytes that match no key.
        utf8::decode($path);

        if ($op eq "get") {
            my ($found, $v) = walk($data, $path);
            exit 1 unless $found;
            emit($v);
        } elsif ($op eq "keys") {
            my ($found, $v) = walk($data, $path);
            exit 1 unless $found;
            if (ref($v) eq "HASH")     { print "$_\n" for sort keys %$v; }
            elsif (ref($v) eq "ARRAY") { print "$_\n" for 0 .. $#$v; }
            else { exit 1 }
        } elsif ($op eq "type") {
            my ($found, $v) = walk($data, $path);
            exit 1 unless $found;
            print kind($v), "\n";
        } elsif ($op eq "length") {
            my ($found, $v) = walk($data, $path);
            exit 1 unless $found;
            my $k = kind($v);
            if ($k eq "array")       { print scalar(@$v), "\n"; }
            elsif ($k eq "object")   { print scalar(keys %$v), "\n"; }
            elsif ($k eq "string")   { print length($v), "\n"; }
            elsif ($k eq "null")     { print "0\n"; }
            else                      { exit 1; }
        } elsif ($op eq "pretty") {
            $coder->indent->indent_length(2)->space_after;
            print text($data);
        } elsif ($op eq "compact") {
            print text($data);
        } elsif ($op eq "set" || $op eq "delete") {
            my @parts = grep { $_ ne "" } split /\x1f/, $path;
            if ($op eq "set") {
                my $raw = $args[2];
                my $value = $args[3] eq "json" ? eval { $in->decode(mark($raw)) } : undef;
                # Not JSON, so the text itself, as characters like the rest.
                if ($args[3] ne "json" || $@) { utf8::decode($raw); $value = $raw; }
                # Make what is not there, the way jq does: a missing key or a
                # null becomes an array when the next segment is a number and an
                # object otherwise, and an array grows, padded with null. A
                # scalar in the way, or a number segment on an object, is
                # status 1.
                my $root = [$data];
                my $slot = \$root->[0];
                for my $part (@parts) {
                    my $is_index = $part =~ /^[0-9]+$/;
                    $$slot = $is_index ? [] : {} unless defined $$slot;
                    if (ref($$slot) eq "ARRAY") {
                        exit 1 unless $is_index;
                        my $arr = $$slot;
                        push @$arr, undef while @$arr <= $part;
                        $slot = \$arr->[$part];
                    } elsif (ref($$slot) eq "HASH") {
                        exit 1 if $is_index;
                        $slot = \$$slot->{$part};
                    } else {
                        exit 1;
                    }
                }
                $$slot = $value;
                $data = $root->[0];
            } else {
                # What leads nowhere, through a missing parent, a scalar or an
                # index past the end, leaves the document as it was.
                exit 1 unless @parts;
                my $last = pop @parts;
                my ($found, $current) = walk($data, join("\x1f", @parts));
                if ($found && ref($current) eq "ARRAY") {
                    splice(@$current, $last, 1) if $last =~ /^[0-9]+\z/ && $last < @$current;
                } elsif ($found && ref($current) eq "HASH") {
                    delete $current->{$last};
                }
            }
            print text($data);
        } elsif ($op eq "merge") {
            my $other = $in->decode(mark($args[1]));
            exit 1 unless ref($data) eq "HASH" && ref($other) eq "HASH";
            # Shallow, matching the other two: the right operand replaces a key
            # rather than merging into it.
            @{$data}{keys %$other} = values %$other;
            print text($data);
        } else {
            exit 2;
        }
        exit 0;
    ' "$op" "$@" 2>/dev/null || rc=$?
    # perl's own statuses, 255 where it died among them, never get out.
    [ "$rc" -eq 0 ] || rc=1
    return "$rc"
}

_json_get_perl()     { _json_pl get "$1" "${2:-}"; }
_json_set_perl()     { _json_pl set "$1" "$2" "$3" "$4"; }
_json_keys_perl()    { _json_pl keys "$1" "${2:-}"; }
_json_valid_perl()   { _json_pl valid "$1"; }
_json_pretty_perl()  { _json_pl pretty "$1"; }
_json_compact_perl() { _json_pl compact "$1"; }
_json_type_perl()    { _json_pl type "$1" "${2:-}"; }
_json_length_perl()  { _json_pl length "$1" "${2:-}"; }
_json_merge_perl()   { _json_pl merge "$1" "$2"; }
_json_delete_perl()  { _json_pl delete "$1" "$2"; }
