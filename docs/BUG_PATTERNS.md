# GRUB2 Review Bug-Pattern Knowledge Base

Recurring bug classes distilled from this project's own reviews (~53 reviews that found confirmed
issues — recount: `ls reviews/*_reasoning.txt | wc -l` — ~60 findings total). Each entry gives a
**signature** (the code shape / what to grep for), why
it is a real bug **specifically in GRUB**, and the **false-positive guard** — the check that must pass
before reporting it, because that guard is what protects the zero-false-positive record.

## How to use this

- **Before** reviewing an MR, look up the touched subsystem in the Subsystem → classes map (bottom of
  this file) and read those class entries first — they are the questions to carry into Phase 1.
- **When** something looks like a bug, find its class below and apply the false-positive guard before
  writing it up. Most historical near-misses were guard failures (embedded array vs pointer, `fd == 0`
  sentinel, cleanup outside the diff hunk).
- **After** a review finds a genuinely new pattern, append it here (see [Maintenance](#maintenance)).

This is a companion to `docs/REVIEW_PROCESS.md` (the workflow) and the global `review` skill, and is
the **authoritative home for bug-class knowledge** — `MEMORY.md` points here rather than keeping a
parallel case list. It is the **GRUB-specific extension of the global `bug-patterns` skill**
(`~/.claude/skills/bug-patterns/` — the generalized, language-neutral catalog): consult that skill for
cross-language patterns and this file for GRUB specifics, and promote a GRUB finding that generalizes
up into the skill. Cross-cutting API facts live in the "GRUB API contracts" section below.

## Class frequency

| Class | Findings | One-line |
|-------|----------|----------|
| resource-leak-error-path | ~15 | alloc/open then early return/goto before the matching free/close |
| docs-ci-build            | ~11 | build breakage, doc/code mismatch, CI misclassification, shell portability |
| driver-device-lifecycle  | ~9  | DMA/ring/queue/protocol handle not stopped/reset/balanced |
| logic-deadcode-ordering  | ~9  | wrong branch order, zero-as-flag, missing guard, wrong table |
| buffer-bounds            | ~7  | overflow, off-by-one, truncated length, underflow, validation bypass |
| null-deref               | ~6  | pointer used before its NULL check |
| return-value-semantics   | ~9  | ignored return, errno leak (even "cosmetic"), error/success conflation |
| api-contract             | ~5  | missing format attr, `%lu` vs `grub_size_t`, wrong enum domain, incomplete table |
| double-free-uaf-dangling | ~6  | free twice, dangling ptr across free (incl. by-value `realloc`), wrong allocator |
| low-level-ub-platform    | ~4  | shift UB, `sizeof(long)`, `%lx` on 64-bit, address ceiling |
| const-storage-mutation   | ~2  | writing through `grub_env_get()` result |
| ci-secret-exposure       | ~1  | secrets printed to CI logs (`set -x`) or passed on argv |
| trust-boundary-state     | ~2  | OS-writable store (EFI var, NVRAM) loaded into env/script without whitelist/auth |

---

## resource-leak-error-path

**Signature:** a successful `grub_malloc` / `grub_xasprintf` / `grub_file_open` / `grub_device_open` /
`fopen`/`fdopen` / EFI `Open` / `grub_netbuff_alloc`, followed by an early `return` or `goto` that
skips the matching free/close (often a later `out:`/`finish:` label frees it, but this path bypasses
the label).

**Why GRUB:** GRUB has no garbage collector and runs in a constrained pre-boot heap (or, for host
tools, on the live system). The happy path usually frees correctly; error paths are where the leak
lives. Even "once per invocation" leaks in host tools are real defects.

**False-positive guards:**
- Is the "pointer to free" actually an **embedded array** (`type f[N]`) rather than a separate
  allocation? Then freeing it is not a leak (and freeing both it and the struct is a *double-free* —
  see that class). (pr196)
- Is `fd == 0` a real descriptor or the **invalid sentinel**? `fd = open(); if (!fd) return;` — 0 is
  invalid, not a leaked fd.
- Does a sink **take ownership**? `grub_env_set()` *copies* its value, so the source buffer must still
  be freed by the caller (pr124, pr160). Confirm ownership before concluding leak-or-not.
- Does an **insert/constructor helper take ownership only on success**? A function that stores the
  passed pointer when it succeeds but, on failure, frees only its *own* allocations leaves the argument
  owned by the caller — so a fix that adds a new early-return/`goto` must free it on that path. Check
  every newly-added exit against the contract the other paths honour (pr233).
- Is there **cleanup outside the diff hunk** later in the function? Read the full function via
  `rtb cat file --ref BRANCH` (the read-only wrapper), not just the diff.
- Compare with a **sibling function** in the same file — the correct pattern next door confirms the
  omission is unintentional (pr115, pr196, pr225, pr160).

**Also covers "state not restored" leaks:** an error path that leaves a global/hardware state changed —
terminal cursor left disabled after an alloc failure (2025-12-0012). Treat "disable X … early return …
(never re-enable X)" like a leak.

**Seen in:** pr115#2, pr124#1/#5, pr127, pr146#3, pr160#1/#2, pr196#2/#3/#4, pr225, pr226#1, pr233
(ofdisk_hash_add new early-return), 2025-05-0103 (MOD_FINI DMA), 2025-06-0010 (awk fd),
2025-12-0012 (cursor).

## driver-device-lifecycle

**Signature:** device init that is not fully reversible; DMA buffers freed while the device is still
`DRIVER_OK`; virtio/USB/NVMe ring or queue reused without consulting the completion side
(`used.idx` / CQ phase) or without resetting host-side indices after a controller reset; EFI
`close_protocol` on a handle that was never opened, or unbalanced open/close.

**Why GRUB:** drivers run against real firmware/hardware during boot. A device left DMA-capable after
its buffers are freed corrupts memory; a queue whose host indices desync from the controller after a
`fini_hw`/`restore_hw` cycle (chainload/kexec) hangs with no message. QEMU masks many of these because
it completes in order and keeps AQA/ASQ/ACQ across disable — real hardware does not.

**False-positive guards:**
- Confirm the device actually reached the DMA-capable state (`DRIVER_OK`) *before* the free (pr133).
- Confirm the ring/queue can genuinely **wrap** or **reset** under real traffic/cycles — trace command
  count vs queue size (pr133, pr156).
- For EFI protocol close: confirm the open was **mutually exclusive** (if/else opens only one) or that
  the handle was zeroed just before the close (2026-02-0008).
- Distinguish "works on QEMU" from "correct" — in-order completion is not a guarantee.
- When a dedicated close/release helper exists (e.g. `close_disk()`), confirm every error path that
  should tear the handle down actually **calls the helper** rather than hand-rolling a partial state
  reset — a bare `dev->opened = 0` without `grub_ieee1275_close()` looks like a close but isn't (pr255).

**Seen in:** pr133#1/#2/#3, pr156, 2026-02-0008 (GOP/EDID close), pr255#1 (I/O-error paths bypassed
`close_disk()`, leaving the firmware `ihandle` open → double-open on retry).

## logic-deadcode-ordering

**Signature:** shell `case` with `x*)` before `x)` (wildcard shadows exact match); a zero-initialized
**value field reused as a "seen" flag** (fails at value 0, e.g. IAID=0); `strncmp` on non-NUL-terminated
data allowing a **prefix match**; a paging entry written into the **wrong table level** (index shift
for one level, base pointer for another); a busy-wait with the timeout code commented out; a fallback
that can yield empty with no `[ -n "$x" ]` guard; a debug string that contradicts its branch.

**Why GRUB:** these are silent-wrong-behavior bugs — a mis-generated `grub.cfg`, a mis-routed DHCP
boot, a corrupted page table, an infinite boot hang, or a misleading diagnostic — not crashes, so they
survive casual testing.

**False-positive guards:**
- First-match-wins: confirm the shadowing branch really precedes and really matches (pr89).
- Zero-as-flag: confirm the field's legitimate range includes 0 and the struct is zero-initialized so 0
  is ambiguous with "unset" (pr127).
- Prefix match: confirm the compared buffer is **not** NUL-terminated and length is not otherwise
  constrained to the literal's length (pr127).
- Wrong table: the `if` guard and the write must reference the **same** level pointer (2025-04-0236).
- Timeout: `CSTS_FATAL`-only exit is insufficient; confirm `grub_get_time_ms()` is truly absent (pr155).
- Compare-before-normalize: if the file has an established normalization step (lowercasing, trimming),
  confirm every identity/pattern check that should be case/whitespace-insensitive actually runs **after**
  that step, not before it — a check placed before normalization silently stops matching equivalent but
  differently-cased/spaced input (pr278).

**Seen in:** pr89#1, pr114 (dead `free(NULL)`), pr127#2/#3, pr155#1, pr196#5, 2025-03-0206
(AC_CHECK_TOOL double-prefix), 2025-04-0236 (paging), 2026-02-0010 (empty ZFS fallback),
pr278 (shim-path `case` match ran before the script's own `tr` lowercase normalization).

## null-deref

**Signature:** a pointer from `grub_strchr` / `grub_strstr`, `fopen`, `grub_loader_register_preboot_hook`,
or a `switch` with no `default` (leaving a pointer NULL), used — deref, pointer arithmetic, `grub_memcpy`
size, `grub_strlen` — before any NULL check.

**Why GRUB:** inputs come from firmware/sysfs/user command lines and can legitimately be absent
(no `|` in a context string, unreadable sysfs file, OOM registration). A crash in a **security
verifier** (`grub_tpcm_verify_string`, appendedsig) blocks boot entirely.

**False-positive guards:**
- Is failure plausible on this path (sysfs race, OOM, missing delimiter)? Compare against a **sibling**
  that does check (pr146).
- For public/header-exported functions, flag as **latent** even if all current callers guarantee the
  precondition — a future caller will not (pr151).
- `p - s` where `p` came from a failed `strchr` becomes a huge `size_t` into `grub_memcpy` — a size,
  not just a deref.

**Seen in:** pr133#4, pr146#1, pr151#1/#2, 2025-07-0295 (`check_arg` NULL `has_space`).

## return-value-semantics

**Signature:** a `grub_err_t`/status return discarded, then an out-param read (`grub_get_datetime`);
`grub_strtol`/`grub_strtoul` endptr compared against NULL; `grub_errno` set by a "best-effort" block
and never cleared before returning `GRUB_ERR_NONE`; a function that returns `errno` on failure but
0/1 for state, with the caller collapsing three states into two.

**Why GRUB:** specific API contracts (see [below](#grub-api-contracts-quick-reference)) make the naive
pattern wrong: `grub_get_datetime()` leaves its out-param **unwritten** on failure (stack garbage on
RTC-less powerpc_ieee1275); `grub_strtoul` signals failure via `grub_errno`, never a NULL endptr;
`grub_env_set` after a leaked errno prints a spurious "out of memory".

**False-positive guards:**
- Confirm the platform's implementation really leaves the out-param unwritten on error (a removed "no
  true time source" comment is a strong tell) and that the module builds on that platform — check
  `grub-core/Makefile.core.def` `enable =` (pr232).
- Confirm the checked variable is the endptr (not a separately-nullable pointer) and error is meant to
  be detected via `grub_errno == GRUB_ERR_NONE` or `endp[0] != '\0'` (pr124).
- Confirm the errno-setting op is genuinely non-fatal and no later real-error path relies on that state
  before the clear (pr126).
- **Before calling a leaked `grub_errno` "cosmetic", trace its consumers to the next error check.** Many
  GRUB functions end in `return grub_errno;` (`grub_terminfo_set_current`), so a stale
  `GRUB_ERR_BAD_NUMBER` from an unrelated best-effort `strtoul` turns a successful setup into a failure
  and the caller silently skips the rest (pr221: console never linked into `terminfo_outputs`). Grep the
  call chain after the leak for `return grub_errno` / `if (grub_errno)`.
- `grub_strtoul`'s `~0UL` means **overflow only**; no digits returns 0 with `GRUB_ERR_BAD_NUMBER`, so
  `n != ~0UL` never detects a bad number (pr246: `exit foo` exits with success). Check `grub_errno`.

**Seen in:** pr115#1, pr124 (endptr), pr126, pr221, pr232, pr246#1, 2025-01-0091 (FITHAW thaw unchecked),
2025-05-0074 (`grub_malloc(0)` misread as error; getline errors unchecked), pr124#3 (`+` that is not a
counter leaves BAD_NUMBER set).

## buffer-bounds

**Signature:** `strcat`/`memcpy` onto an **exactly-sized** buffer; a one-octet length field
(`grub_uint8_t *p; *p++ = wide_len`) that truncates while the full data is copied; a length loop with a
**double increment** (`for (t=…; *t; t++)` whose body also does `*t++`); a disk driver that never sets
`disk->log_sector_size` while using a native (4K) block size internally; a prefix concatenated with no
separator (first token swallowed); size math on header-derived values with bare `-`/`+` (e.g.
`file_size - real_size - SECTOR`) that can **underflow** to a huge `grub_size_t`; a refactor that
replaces a bounds-checked `grub_file_read()` with `grub_memcpy` from a preloaded buffer, dropping the
read's implicit short-read check.

**Why GRUB:** these run on attacker-influenced on-disk/on-wire data (filesystem parsers, DHCP options,
menu titles) in a shared heap, so an overflow corrupts `grub_mm` metadata. The 4K-sector case forwards
512-unit counts as 4K LBAs → 8× write into a 4096-byte buffer.

**False-positive guards:**
- Confirm the counted length actually feeds the allocation/copy target (miscount must undersize the
  real write) (2025-05-0221).
- Confirm the producer sizes to exact `strlen+1` with **no slack** at every return (pr146).
- 4K overflow only bites when native sector size can differ from 512 and the driver does not translate
  counts by `block_size` (pr155).
- Check the sibling path: pr127's IPv6 option length is 16-bit and fine — only the 8-bit IPv4 path
  wraps; do not flag the correct one.
- Underflow in size math: confirm the subtraction can go negative on crafted input (small file, large
  header-derived `setup_sects`) and is **not** guarded by `grub_sub`/`grub_add` (safemath.h) — the
  correct fix errors out on wrap. A sibling loader that does use `grub_sub` confirms the omission
  (pr240: `i386/pc/linux.c` checks, `i386/linux.c` did not).
- Validation-exemption bypass: when a bounds-check loop exempts certain entries by type/kind (e.g.
  skips `SHT_NOBITS` sections), confirm nothing **else** later dereferences one of the exempted entries
  by following an index/link field (`e_shstrndx`, `sh_link`) without separately checking that specific
  target's type/offset — the exemption for "doesn't need file backing" and "safe to trust its offset"
  are different claims, and conflating them lets a crafted input pick an exempted entry as the target.
- A new bound `size > A - B` is void when `A < B` can happen: check that every operand derived from a header
  field is validated somewhere (pr348: `inode_size - data_offset`, `log2_inode` never checked in
  `grub_xfs_sb_valid()`, so 128 - 176 wraps). A wrap that is "rejected" only because a huge value truncates
  to a negative `int` is luck, not a guard.
- A range check must use the same coordinates as the allocation: pr377 checks unmasked Mach-O addresses while
  `xnu_kernel64` allocates from `& 0x0fffffff` ones (write ~512 MiB past the chunk). A length check against
  the generic header (`cmdsize >= 8`) does not cover hooks that read a larger struct; also confirm the header
  itself fits before reading it.
- A count raised to a minimum (`nstripes ? : 1`) for the size check, while a later path assumes a geometry
  that needs more entries (RAID10 retry reads `stripe[1]`), is an exempt case (pr327).

**Seen in:** pr327 (RAID10 `nstripes` 0/1), pr332#2/#3 (`h->len` vs area size, `data[end-1]` at `end == 0`),
pr348 (symlink bound wraps), pr377#1/#2 (masked vs unmasked range, undersized `cmdsize`), pr127#4 (DNS option length),
pr146#2 (strcat), pr155#3 (log_sector_size), pr159 (missing separator), pr240 (i386/linux.c prot_file_size underflow /
memcpy dropped read bounds), 2025-05-0221 (title length double-increment), pr286 (ELF `SHT_NOBITS` section-bounds
exemption bypass), pr324 (RAID10 `validate_segment` rewritten but `far == 0` still accepted with the offset flag: read
succeeds without writing the buffer; when an MR rewrites a validation condition, re-derive every exempted branch), pr245
(`tail += sz` wrong base/length past the NUL).

## double-free-uaf-dangling

**Signature:** two `grub_free()` on the same address (often `grub_free(x->field)` then `grub_free(x)`
where `field` is the struct's first embedded array); a pointer returned from a function that is a
**static** buffer, then freed by the caller and again by teardown; an EFI-owned pointer temporarily
pointed at a `grub_malloc`'d buffer that is freed while the pointer is still installed (before
`UnloadImage`), or freed with the wrong allocator.

**Why GRUB:** freeing the same address twice corrupts the `grub_mm` free-list. The EFI case is worse:
firmware frees `loaded_image->file_path` with the **EFI pool allocator (FreePool)**, so a `grub_malloc`'d
pointer left there is a mismatched free / UAF, not just a leak.

**False-positive guards:**
- Check the struct definition: is `field` an **embedded array as the first member** (address == struct
  address)? Then it is one double-free, not two frees (pr196).
- Is the returned pointer a **static/borrowed** buffer, or is ownership transferred by NULLing the
  source? (2026-01-0039)
- For `grub_free(x)` … later `grub_free(x)` on the **same** pointer: confirm `x` is not set to NULL
  or reassigned between the two frees — `grub_free(NULL)` is a safe no-op, so an intervening
  `x = NULL` makes the second free harmless; its *absence* is what makes the xHCI teardown a real
  double-free (2025-05-0103).
- For EFI: confirm the override pointer is still installed at the free/goto, restore the original
  (NULL here) and free the buffer before `grub_efi_unload_image()`; verify no *new* double-free is
  introduced (freeing the ctx does not free `ctx->file_path`) (pr226).

- **By-value `realloc`:** `p = grub_realloc (p, n)` inside a callee that received `p` by value only
  changes the callee's copy. Read `grub_realloc` (`kern/mm.c`): when the block cannot grow in place it
  allocates, copies and **frees the old block**, so the caller keeps a freed pointer (use after free, then a
  double free at its own `grub_free`) and the new block leaks. A `grub_malloc (1024)` block has exactly 1024
  payload bytes, so any larger request takes the copy path (pr241#1). Fix: return the buffer (`char **`).
- A `grub_free (p)` in a retry branch without `p = NULL`, followed by a `goto` to a cleanup label that frees
  `p` again, is the same shape (pr124#2, `file_info`).
- **A shared field reused as a handle:** code that later frees or wipes "through" a struct field that other
  paths overwrite (pr332: `put(&cargs.key_data)` after the protector loop or the passphrase prompt replaced
  and freed `key_data` → memset on freed heap, and the real secret is never wiped). Keep the owned pointer in
  its own local.
- **Unload hook vs new state:** `grub_loader_set()` runs the *previous* unload hook; if that hook now frees
  globals the new command has already filled (pr354: `kernel_file`), the second `linux` frees its own
  kernel. Fix: `grub_loader_unset ()` before resolving, as multiboot/xen do.

**Seen in:** pr332#1, pr354, pr124#2, pr196#1, pr226#2, pr241#1, 2025-05-0103 (`controller_data`), 2026-01-0039 (static
MFA password).

## low-level-ub-platform

**Signature:** left-shift by a count `>=` the type width (`0xffffffff << (32 - mask)` with `mask == 0`);
`%lx`/`%08lx` on a `grub_uint64_t`; `sizeof(long)` for a spec-defined 64-bit value; passing a
platform address ceiling (`GRUB_EFI_MAX_USABLE_ADDRESS`) to an allocator that ignores it
(`ALLOCATE_ANY_PAGES`).

**Why GRUB:** GRUB targets many ABIs, including ILP32 EFI (i386-efi, arm-efi) where `long` is 32-bit.
Shift-by-width is C99 UB and **architecture-dependent** (x86 masks the count to 5 bits → `<<0`;
ARM's barrel shifter → 0), so the same code routes differently per arch.

**False-positive guards:**
- Confirm the shift operand is genuinely `>=` the type width and the value width matches (32 really is
  the width) (pr165).
- Confirm the argument is truly 64-bit on all target ABIs (not already a `long`/pointer that matches
  `%lx` everywhere) (2025-04-0214).
- Confirm the module is actually built for a 32-bit EFI platform via `Makefile.core.def` `enable =`,
  else `sizeof(long)` is 8 by accident (pr124).
- The address-ceiling issue only bites on platforms that enforce a usable-address limit (2025-04-0198).

**Seen in:** pr124 (`sizeof(long)` LoaderFeatures), pr165 (`/0` shift), 2025-04-0198 (ANY_PAGES),
2025-04-0214 (`%lx` on uint64).

## const-storage-mutation

**Signature:** `const char *v = grub_env_get(...);` then a write through it — temporary
`*p = '\0'; …; *p = '.';` or a permanent in-place edit via a `(char *)` cast.

**Why GRUB:** `grub_env_get()` returns a pointer into the **shared environment hash table**. Any write
(even write-then-restore) is UB and briefly or permanently corrupts global env state that other readers
depend on.

**False-positive guard:** confirm the source is `grub_env_get` (internal storage), not a caller-owned
copy — a `grub_strdup`'d buffer is fine to mutate. Fix: `grub_strdup` before mutating, `grub_free` after.

**Seen in:** pr124#3 (temporary NUL-term), pr124#4 (permanent `blsdir` rewrite).

## docs-ci-build

**Signature:** a refactor that drops an enumerator during an enum move (build break); `grub_free` of a
struct member that does not exist; a new module that `#include`s a header not added in the same commit;
a header include-guard macro that collides with another file; a CI test whose `TYPE:` differs from its
origin matrix; docs and code disagreeing on a delimiter; `AC_CHECK_TOOL` given an already-prefixed tool
name (double prefix); `mv` replacing a file's inode (dropping mode/ownership/ACLs/SELinux context); a
CI/shell script with `#!/bin/sh` using bash-only syntax (`set -o pipefail`, `[[ … ]]`, `=~`) that
aborts under the job image's dash/busybox `ash`.

**Why GRUB:** the compile-break variants stop the whole tree building; the doc/CI variants silently
mis-configure (a user following official docs gets a non-functional auth config; a CI job tests the
wrong platform).

**False-positive guards:**
- For "leak/free of member X": confirm X really is absent from the struct **and** not already freed on
  the same path (Coverity-driven fixes often misread the structure) (2025-03-0211).
- Grep the include-guard macro tree-wide to confirm a **real duplicate** exists (pr124).
- Cross-check each moved CI test's `TYPE:` against `origin/master` (pr132).
- For `mv` metadata: the temp file's mode must actually differ from the target and no `chmod` restores
  it; atomicity is a legitimate goal, so this is a trade-off needing an author decision (pr216).
- For `#!/bin/sh` + bash-isms: confirm the job image's `/bin/sh` is really not bash (release-cli/alpine
  = busybox ash; many CI images = dash) and that a sibling script uses `#!/bin/bash` deliberately — the
  lower-risk fix is POSIX syntax, not the bash shebang unless the image is confirmed to ship bash (pr238).
- **Shellcheck "fixes" that change behaviour** — reproduce each in `/tmp` with `bash` and `dash` (pr353):
  quoting a list that callers split on purpose (`grub_move_to_front "${list}"` gets one argument); quotes
  added inside an **unquoted heredoc** are emitted literally into `grub.cfg` (`initrd " /a /b"`); switching
  a sed script to double quotes inside backticks halves backslashes twice; `ls ./*.po | cut -d. -f1` yields
  empty names; `test "$x" != ;` after dropping the `x` prefix and its operand is a syntax error (status 2).
- `a && b && c` under `set -e` does **not** abort when `a` or `b` fails — only the last command counts
  (pr329). Check what the script does next before calling it harmless.
- Before reporting a vendored-script change, confirm GRUB's build actually runs that script (pr353: the
  libgcrypt helper scripts are not run; demoted to an observation).

**Seen in:** pr329 (`&&` under `set -e`), pr353#1-#5 (quoting regressions), pr89#2, pr124 (guard), pr132, pr216, pr238
(`#!/bin/sh` + `pipefail`/`[[`), 2025-03-0102 (ARGON2ID enum), 2025-03-0211 (phantom member), 2025-06-0183 (stale
"sorted" comment), 2025-07-0005 (missing TPCM header).

## api-contract

**Signature:** a printf-style function declared without `__attribute__((format(...)))`; a bitmask from
the **wrong enum domain** (`type & GRUB_FILE_TYPE_MASK` where `type` is a verify-string-type enum); a
lookup/error table missing codes that are defined in the header; multi-value CLI output built with the
wrong separator (space where GRUB's parser wants comma).

**Why GRUB:** these break a documented contract silently — no compiler check on format strings, a
verifier that dispatches on a garbage type, `grub_efi_perror()` reporting "unknown error" for real
failures, or extra `--users` becoming stray positionals that lock users out.

**False-positive guards:**
- Confirm the function is genuinely printf-style and a sibling (`grub_error`) carries the attribute;
  flag even with no live caller bug (latent) (pr135).
- Confirm the masked value's declared type belongs to a different enum than the mask constant
  (2025-07-0005).
- Confirm the missing codes are reachable status values, not aliases already present under another
  string (2025-06-0183).
- Confirm GRUB's documented syntax (comma-separated `--users`) and that 2+ names are really emitted
  space-separated (pr89).

- `%lu`/`%lx` with a `grub_size_t`/`grub_addr_t` is a `-Wformat` mismatch on **32-bit** ports (there it is
  `unsigned int`), and `-Werror` is on by default (`configure.ac`, `--disable-werror`). Use `PRIuGRUB_SIZE`
  / `PRIxGRUB_ADDR`. Confirm the callee carries `__attribute__ ((format ...))` (`grub_real_dprintf` does) and
  that the file builds for a 32-bit platform (`Makefile.core.def` `enable =`); say it was not compiled (pr241#4).

**Seen in:** pr89#3, pr135, pr241#4, 2025-06-0183 (error table), 2025-07-0005 (wrong enum mask).

## ci-secret-exposure

**Signature:** a CI/shell script that handles a secret (GPG private key, passphrase, `CI_JOB_TOKEN`,
registry password) while running under `set -x` (xtrace) — every command, with variables expanded, is
printed to the job log; or a secret passed on a command line (`gpg --passphrase "$X"`, `curl --header
"JOB-TOKEN: $T"`) where it appears in the trace and the process argument list.

**Why GRUB:** release jobs sign tarballs with a long-lived GPG key, and CI job logs are visible to
project members (public for public projects, and leaking via forks/artifacts). A leaked signing key +
passphrase lets anyone forge valid signatures on GRUB releases — defeating the entire signing step.
GitLab log masking is opt-in per variable and only applies to values meeting its charset/length rules
(a passphrase often will not qualify), so it is not a reliable control.

**False-positive guards:**
- Confirm the script both runs with `-x` (or passes a secret on argv) **and** actually touches a secret
  variable on a traced line — a `-x` script with no secrets is fine (keep it for debugging).
- Do not count GitLab masking as mitigation; it is opt-in and constrained.

**Fix:** drop `-x` from secret-handling scripts (or bracket only the secret commands with `set +x` …
`set -x`); pass secrets via `--passphrase-fd`/a file or the environment rather than argv.

**Seen in:** pr238 (`sign-artifacts.sh`/`upload-artifacts.sh` traced the GPG key, passphrase, job token).

---

## trust-boundary-state

**Signature:** new code that imports state from a store the running OS (or a less-privileged party) can
write — an EFI variable, IEEE 1275 NVRAM (`/options` properties), a saved script/label — straight into
`grub_env_set()`, script execution or a menu entry, with no whitelist, no attribute check
(`GRUB_EFI_VARIABLE_RUNTIME_ACCESS`), no lockdown check and no authentication.

**Why GRUB:** security settings are read **once, at module init, from the environment**, and their
enforcing default only applies when the variable is unset: `GRUB_MOD_INIT(pgp)` takes `sec` from a preset
`check_signatures` and sets `enforce` only `if (!val)`, so a preset `no` wins and `grub_pubkey_init()` returns
`SKIP_VERIFICATION`. Lockdown only protects what it explicitly checks. A replayed saved label runs without the
entry-level `entry->restricted` authentication that `grub_menu_execute_entry()` applies to a live entry.

**False-positive guards:**
- Find the **exact consumer** of the injected value and show the enforcement it skips (here `pgp.c`
  init order); a variable nothing reads (`lockdown`, `shim_lock`) is not a finding.
- State the **writer precondition** honestly: if no writer exists in the tree, who can write the store and
  with which attributes is "not verifiable from the tree" — do not assert "root can write it via efivarfs".
- "No capability beyond editing `grub.cfg`" holds only if `grub.cfg` is unauthenticated. Check for `--pubkey`
  / `check_signatures` / GPG-signed config: there the injected value defeats a documented guarantee.
- Look for the tree's own precedent for the safe form: `kern/efi/sb.c` honours `MokSBState` only without
  `RUNTIME_ACCESS`; `appendedsig.c` refuses changes under lockdown; `loadenv` supports a variable whitelist.
- **Secrets crossing GRUB's own trust boundary** (cached keys, passphrases): a "discard on untrusted input"
  guard must reach every copy, not only the registry — keys already copied into a pending initrd context
  survive the clear (pr346#2). Grep every `grub_memcpy` of the secret and every free path (wiped or not).
- **Verified bytes vs used bytes:** when GRUB verifies a file through its own reader but hands a *host path*
  to another program (grub-emu → kexec), a size-only match does not prove the loaded bytes are the verified
  ones (pr354). Weigh the writer precondition (host root) before calling it an issue.

**Seen in:** pr247#1 (`GRUB_ENV` variable applied unfiltered after `grub_lockdown()`), pr241 (replayed label
skips `restricted`; reported as a note because it needs NVRAM write access), pr346#2 (key survives the
guard in the initrd context), pr354 (verify-then-kexec gap; note, needs host root).

---

## GRUB API contracts quick reference

Facts that turn a "looks fine" into a bug (or a false positive into a non-issue):

- `grub_env_get()` returns a pointer into **shared env storage** — never mutate; `grub_strdup` first.
- `grub_env_set()` **copies** its value — the caller still owns and must free the source buffer.
- `grub_strtol`/`grub_strtoul` **never** set `*endp` to NULL; failure is signalled via `grub_errno`.
  Correct check: `grub_errno == GRUB_ERR_NONE` or `endp[0] != '\0'`. `if (endp != NULL)` is dead code.
- `grub_get_datetime()` returns `grub_err_t` and leaves its out-param **unwritten on failure** (e.g.
  `GRUB_ERR_IO` on RTC-less powerpc_ieee1275). Always check the return before reading the struct.
- libtasn1 UTCTime/GeneralizedTime: `PUT_AS_STR_VALUE` sets `*len = data_size + 1` and appends a NUL,
  so `raw_time_len - 1` at the call site is **correct, not an off-by-one** (pr232).
- `grub_malloc(0)` return is implementation-defined and may be NULL — do not treat a legitimately
  empty allocation as an error.
- `grub_free(NULL)` is safe (no guard needed before it).
- Size arithmetic on untrusted/header-derived values uses `grub_sub`/`grub_add`/`grub_mul`
  (`include/grub/safemath.h`), which return non-zero on wrap — bare `-`/`+` can underflow a `grub_size_t`
  to a huge value. Prefer the helper and error out on wrap.
- EFI `loaded_image->file_path` is freed by firmware with the **pool allocator (FreePool)**, not
  `grub_free` — never leave a `grub_malloc`'d pointer installed there across `UnloadImage`.
- `sizeof("literal")` includes the NUL (`sizeof("BOOT_IMAGE=") == 12`).
- Which platforms build a module: check `grub-core/Makefile.core.def` `enable =` before reasoning about
  reachability or `sizeof(long)` width.

(See `DUMP_MEMORY.md` "Key Technical Patterns" for deeper, domain-specific notes: TPM2 wire format,
libtasn1 append-only SEQUENCE OF, FIPS 204 ML-DSA, `_FORTIFY_SOURCE`, IEEE 1275 NVMe naming, C shift UB.)

## Subsystem → classes-to-check map

Before Phase 1, read the class entries listed for the subsystem the MR touches:

- **EFI** (chainloader, linux efi, efi_gop, bli, efidisk): double-free-uaf-dangling (file_path
  pool-vs-malloc), resource-leak (handle Close / balanced close_protocol), driver-device-lifecycle
  (protocol open/close balance), low-level-ub-platform (`sizeof(long)`, ANY_PAGES), trust-boundary-state
  (variables loaded into the env: attributes, whitelist, lockdown — pr247).
- **IEEE 1275 core** (init, openfw, cmain, nvram, terminfo console): return-value-semantics (stale errno
  consumed by `return grub_errno` — pr221), double-free-uaf-dangling (by-value `realloc` — pr241), api-contract
  (`%lu` vs `grub_size_t` on 32-bit powerpc/i386-ieee1275), trust-boundary-state (NVRAM-saved label replay).
- **Block / bus drivers** (nvme, xhci/usb, virtio): driver-device-lifecycle (DMA free, ring/queue
  reset, DRIVER_OK, descriptor reuse), buffer-bounds (log_sector_size), low-level-ub-platform
  (64-bit BAR), logic-deadcode-ordering (wait timeout), double-free (controller_data).
- **Net / DHCP / HTTP** (net/…): resource-leak (netbuff), buffer-bounds (option length octet),
  logic-deadcode-ordering (non-NUL `strncmp` prefix, zero-value-as-flag).
- **Crypto / secure boot** (appendedsig, pkcs7, x509, tpm2, luks2): resource-leak (ASN.1/DER buffers),
  double-free (embedded array), null-deref (verifier prefix), return-value-semantics (uninit datetime),
  api-contract (wrong enum mask).
- **grub-mkconfig / `*.in` shell**: logic-deadcode-ordering (case order, empty-var guard), docs-ci-build
  (delimiter, `mv` metadata), api-contract (`--users` comma).
- **Boot loaders** (linux, linux16, chainloader, efi linux): buffer-bounds (header-derived size
  underflow, `grub_memcpy` replacing a bounds-checked `grub_file_read`), double-free-uaf-dangling (EFI
  `file_path` pool-vs-malloc).
- **Firmware disk** (ieee1275 ofdisk): resource-leak-error-path (insert helper takes ownership only on
  success; a new early-return must free the argument), null-deref / UAF (canonical-path handling).
- **CI / `.gitlab-ci.yml` + `.gitlab-ci/script/`**: docs-ci-build (test `TYPE:` classification,
  `#!/bin/sh` running bash-isms), ci-secret-exposure (`set -x` / argv with GPG key, passphrase, token).
- **Paging / MMU** (lspaging, page tables): low-level-ub-platform (`%lx` on uint64, wrong table level).
- **Build** (configure.ac, awk, headers): docs-ci-build (enum drop, include guard, missing header in
  commit, AC_CHECK_TOOL prefix), resource-leak (awk fd close).

---

## Maintenance

This KB is derived from `reviews/*_reasoning.txt`. When a new review finds a pattern that is not
already represented:

1. Add its `### review-id — title` line to the relevant class's **Seen in** list.
2. If it is a genuinely new class or a stronger false-positive guard, add/extend the entry.
3. Update the [Class frequency](#class-frequency) table (approximate counts are fine — they are here for
   proportion, not precision; re-derive with `ls reviews/*_reasoning.txt | wc -l` for the review total).

Do not transcribe whole reasoning files here — this is an index of *patterns and guards*, with pointers
back to the reviews that hold the full analysis.

**Iterate periodically.** A one-off finding is not a class; when a pattern **recurs** (or clearly
generalizes), promote it: sweep new `reviews/*_reasoning.txt` for repeat shapes during doc refreshes
and after each review batch, and fold them into the right class (signature + false-positive guard +
"Seen in"). Don't let a recurring pattern live only in individual reviews.
