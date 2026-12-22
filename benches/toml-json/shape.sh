#!/usr/bin/env bash
# nutshell/benches/toml-json/shape.sh - the large file the toml benches read
# https://github.com/orgrinrt/nutshell
#
# Generated and the same every time, in a task tracker's shape: an `[[action]]`
# table of six or seven string keys, a note of about 700 bytes written as one
# basic string with `\n` and `\"` escapes, and every seventh entry a `"""`
# string over several lines. No float and no date-time. Sourced by the benches
# that price a large file, so they price one shape.

# bench_tracker_toml <bytes> <file> -> a tracker-shaped file of at least that many bytes
bench_tracker_toml() {
    local want="$1" file="$2" i=0 chunk="" key
    local note='Commits 1a00511d and 42599414 on the trunk carry the state file at 5814 and 249840 lines, which is one set written twice; #2874 put it back and #2875 guards the set. Every clone fetches the blob, and taking it out needs the history written again, which is a call for later.\n\nMoved here from another list of tasks (kind question). State at the move: waiting at 2026-10-31T16:34:50Z, held by its author.\nOptions: leave it; write the history again to drop the blob; fold it into the work on the data tree\nParts: reader, writer\nSubjects: storage\nThe author wrote: \"file this as one that is mine to answer, and carry it with the rest until then\".'
    while :; do
        key="a_ticket_about_thing_number_${i}_in_the_storage_part_"
        chunk+="[[action]]"$'\n'
        chunk+="key = \"${key}\""$'\n'
        chunk+="what = \"a ticket about thing number ${i} in the storage section, with a long enough title\""$'\n'
        chunk+='owner = "op"'$'\n'
        chunk+='lane = "tasks-for-storage"'$'\n'
        chunk+="done_when = \"file..records/tasks/closed/${key}\""$'\n'
        (( i % 5 )) || chunk+="source = \"source@f1a2e3cc7f40:data/registry/task/items/${key}.toml\""$'\n'
        chunk+="note = \"entry ${i}: ${note}\""$'\n'
        if (( i % 7 == 0 )); then
            chunk+='detail = """'$'\n'
            chunk+="The detail of ${i}, over several lines."$'\n'
            chunk+='A second line, with a "quote" and a back\\slash folded \'$'\n'
            chunk+='   into the one before it.'$'\n'
            chunk+='"""'$'\n'
        fi
        chunk+=$'\n'
        i=$(( i + 1 ))
        (( ${#chunk} < want )) || break
    done
    printf '%s' "$chunk" > "$file"
}
