#!/bin/sh
# Which barriers a program named by WINMAC_MTL4_ALIAS_BEFORE gets (tools/metal/bridge/alias-before.h). Needs no Mac.
set -eu
root=$(cd "$(dirname "$0")/../../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/check.c" <<'C'
#include <stdio.h>
#include "alias-before.h"

static int failed;
static void want(int ok, const char *what) { if (!ok && !failed) printf("FAILED: %s\n", what); if (!ok) failed = 1; }

int main(void)
{
    want(!alias_is_named(0) && !alias_is_named(7), "nothing is named with the switch off");
    alias_name(7); alias_name(9); alias_name(7); alias_name(0);
    want(alias_named_n == 2, "a pipeline is named once, and 0 is none");
    want(alias_is_named(7) && alias_is_named(9) && !alias_is_named(8) && !alias_is_named(0), "the named ones and no other");
    for (int i = 0; i < 2 * ALIAS_NAMED_MAX; i++) alias_name(100 + i);
    want(alias_named_n == ALIAS_NAMED_MAX && alias_is_named(7), "a full list takes no more and keeps what it has");

    want(alias_named_needs(0, 0, 1) == 0, "nothing written: no barrier");
    want(alias_named_needs(1, 0, 1) == ALIAS_AFTER_COMPUTE, "compute of an earlier encoder");
    want(alias_named_needs(0, 1, 1) == ALIAS_AFTER_RENDER, "a render pass");
    want(alias_named_needs(0, 0, 0) == ALIAS_INSIDE, "work of the same encoder");

    // Random streams of commands: a named program sees every write before it; the others ask for nothing.
    unsigned seed = 42;
    for (int run = 0; run < 100000; run++) {
        int due = 0, due_render = 0, open = 0, opened_at = -1;
        int by_compute = 0, by_render = 0, inside = 0; // writes not yet visible at other addresses
        for (int at = 0; at < 32; at++) {
            seed = seed * 1664525u + 1013904223u;
            const unsigned dice = seed >> 29;
            if (dice == 0) { // a render pass that writes buffers ends the compute encoder
                if (open) { due = 1; by_compute |= inside; inside = 0; open = 0; }
                due_render = 1; by_render = 1;
                continue;
            }
            if (dice == 1 && open) { due = 1; by_compute |= inside; inside = 0; open = 0; } // the bridge ends it itself
            if (!open) { open = 1; opened_at = at; }
            if (dice < 4) {
                const unsigned needs = alias_named_needs(due, due_render, opened_at == at);
                if (needs & ALIAS_AFTER_COMPUTE) by_compute = 0;
                if (needs & ALIAS_AFTER_RENDER) by_render = 0;
                if (needs & (ALIAS_AFTER_COMPUTE | ALIAS_AFTER_RENDER)) due = due_render = 0;
                if (needs & ALIAS_INSIDE) inside = 0;
                want(!by_compute && !by_render && !inside, "a named program sees every write before it");
            }
            inside = 1; // it writes
        }
    }
    if (!failed) puts("alias-before: passed");
    return failed;
}
C
${CC:-cc} -std=gnu11 -O1 -Wall -Wextra -Werror -I"$root/tools/metal/bridge" "$tmp/check.c" -o "$tmp/check"
"$tmp/check"
# The bridge asks at both kinds of dispatch, and notes where it opens a compute encoder.
submit="$root/tools/metal/bridge/mtl4-cmd-submit.h"
[ "$(grep -c 'M4_ALIAS_BEFORE(o\[[08]\]);' "$submit")" = 2 ] && [ "$(grep -c 'alias_opened_at = at;' "$submit")" = 1 ] ||
    { echo "FAILED: a dispatch in mtl4-cmd-submit.h does not ask"; exit 1; }
