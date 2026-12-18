# AI Review: GRUB release 2.18-rc1 -> 2.18-rc2

**TL;DR:** 40 commits reviewed; most of the hardening is sound, with no regressions found for valid filesystems.
3 issues:
- ieee1275 RAID install: one failing peer makes all later peers skip the GRUB install (stale `grub_errno`).
- ieee1275 RAID install: NVRAM `boot-device` lists disks of unrelated md arrays and can drop the real boot peer.
- relocator: `free_subchunk()` fix is incomplete; a leftover subchunk still hits a NULL dereference (EFI).

## Summary

Range `grub-2.18-rc1..grub-2.18-rc2` (release commit da9f41c07): 40 commits, 26 files. The release commits were
reviewed directly, not the merge requests that carried them. The range was split into five groups by risk. Each
group had a review agent and then a separate adversarial agent, and corrections went back to the review agent. All
source was read at the release tags. Nothing was built or run, and the bootstrap script was not run. A sixth pass
(G6) then looked across the whole range for anything G1-G5 had not covered, and was checked the same way.

| Group | Scope | Commits | Result |
|---|---|---|---|
| G1 | ieee1275 RAID-member boot device and PReP peer install, osdep stubs | 3 | 2 issues |
| G2 | net/dns, lib/relocator, video_fb, kern/verifiers, compiler-rt | 5 | 1 issue (incomplete fix) |
| G3 | xfs | 8 | No issues found |
| G4 | btrfs | 8 | No issues found |
| G5 | nilfs2, reiserfs, hfspluscomp, ntfscomp, bfs, affs, f2fs; build/tooling; version bump | 16 | No issues found |
| G6 | Gap-hunt: full-diff audit, bootstrap, efi/api.h, gcrypt sed, release hygiene, callers | 40 | No issues found |

Range facts that differ from the published changelog: there are 40 commits, not 39, and 8 btrfs commits, not 9.
Two btrfs commits that look related to this range (82f7b676b, a214f007d) were already in rc1. No commit in the
release changes `check_btrfs_header()` handling.

Pre-existing defects found in neighbouring code are listed in each group's "Additional findings". None of them was
introduced by this release. The most notable ones are:
- hfspluscomp: a block mask (`pos & ~65536`) that probably makes reads of some valid compressed files fail (G5).
- bfs: the node size on 32-bit AFS builds can wrap around, giving a too-small allocation (G5).
- xfs: the size of an extent-format symlink is not limited, so a corrupt image can force a huge allocation (G3).
- ntfscomp and hfspluscomp: after a failed decode, the block cache can serve stale or damaged data (G6).
- Release hygiene: no SBAT level change and no NEWS, tests or docs update in the range (G6).
- relocator: several suspect pointer assignments for leftover pages (G2).

## G1: ieee1275/PowerPC RAID-member boot-device and PReP peer install

**Commits:**
1. **8d23a47e1** - ieee1275: add RAID member boot-device support
2. **aa1a1278d** - ieee1275: auto-install GRUB to RAID member PReP partitions
3. **0c0dbe7fb** - osdep: Add grub_install_raid_prep_peers() stubs for non-Unix platforms

Interaction with other groups: none (the files are not touched by G2-G5).

For more details, see [release-2.18-rc2_G1_investigation.txt](https://gitlab.freedesktop.org/pvalena/grub/-/blob/main/reviews/release-2.18-rc2_G1_investigation.txt).

### Issues Found

1. **util/grub-install.c:main (PReP peer loop) — grub_errno is never cleared between peers, so one failing peer
   makes every later peer be skipped** — The loop calls `grub_util_get_grub_dev (*pp)` (returns NULL and leaves
   `grub_errno = GRUB_ERR_BAD_DEVICE` when `stat` of the guessed `/dev/<disk><suffix>` fails),
   `grub_device_open` (leaves "no such partition" when the partition does not exist) and `write_to_disk`, and only
   warns; nothing resets `grub_errno`. With the stale error, the next peer fails inside
   `grub_util_biosdisk_get_grub_dev` (util/getroot.c: `if (grub_errno != GRUB_ERR_NONE) return 0` right after
   `grub_util_find_partition_start`, and `grub_disk_open` returns NULL on a set `grub_errno`), so it is reported
   as "RAID: cannot resolve GRUB device for ..., skipping" (or, if it gets further, "not a valid PReP partition";
   `grub_disk_read` and `grub_disk_write` also return the stale value). Failing state: install on `/dev/sda1`
   (PReP) with a three-disk md array where `readdir` of `/sys/block/md0/slaves` yields sdc before sdb and sdc has
   no partition 1, or a multipath peer whose mapper name does not start with `mpath` (WWID alias) and so yields a
   non-existent `/dev/<name>1`. sdb, a valid PReP peer, is then skipped and left without GRUB, while the NVRAM
   boot-device list (commit 1) still advertises it. Local root tool, no security angle. Fix: set
   `grub_errno = GRUB_ERR_NONE` at the start of each loop iteration and after each skip path; also hold the
   `grub_util_get_grub_dev` result in a `char *` and `free` it.

---

2. **grub-core/osdep/unix/platform.c:add_multiple_raid_bootdevices — NVRAM boot-device list takes members of every
   md array of any partition of the install disk, not only the boot array** — The non-DM branch scans
   `/sys/block/<disk>/<disk><N>/holders/md*` for all partitions N and adds all `slaves` of each array (the DM
   branch likewise). Failing state: `sda` holds the PReP (sda1), the boot RAID1 (sda2+sdb2) and a partition of a
   separate data array with disks sdc and sdd that have no PReP. `boot-device` becomes `sda sdb sdc sdd`
   (disk-level paths, no PReP check). The list is capped at `BOOTDEV_MAX_PATHS` (5) after the install disk, in
   `readdir` order, with only a warning, so on larger layouts the real boot peer can be dropped while data-only
   disks stay. Fix: only list peers that carry a PReP of the install partition number (the check the install side
   already makes in `grub_install_raid_prep_peers`), or restrict to the array holding the boot partition.

### Additional findings

- Observations (not issues): `grub_util_get_grub_dev()` result is stored in a `const char *` and never freed (a few
  bytes, one-shot tool). The `own_ofpaths` copy in `add_multiple_raid_bootdevices` checks only `seen_count`, not
  `BOOTDEV_BUFFER` (1000); FC output is already bounded, a non-FC `ofpathname` emitting 1000 or more bytes would
  overflow, which needs a root-owned helper or hostile PATH; fix is the same bound used at the other copy sites.
  Same-array peer enumeration in `grub_install_raid_prep_peers` could in theory overwrite a same-numbered
  PReP-typed partition on a disk of an unrelated array; `is_prep_partition` gates it and `grub_disk_write`
  range-checks, so this is theoretical.
- Commit 3: the stubs are correct. `grub-core/osdep/platform.c` includes `windows/platform.c` for MinGW/Cygwin and
  `basic/no_platform.c` for AROS; `platform_unix.c` pulls `unix/platform.c` for every other system, so all targets
  now define `grub_install_raid_prep_peers`. `add_multiple_*_bootdevices` are only referenced from
  `unix/platform.c`, so no further stubs are needed. Note (pre-existing): in `osdep/platform.c` the second
  `#elif defined (__MINGW32__) || defined (__CYGWIN__) || defined (__AROS__)` can only match AROS.
- Non-RAID regression check: for a plain SCSI disk `add_multiple_raid_bootdevices` returns a single path (no space)
  and `grub_install_register_ieee1275` falls through to the old code unchanged (extra `ofpathname` run, same
  result); plain NVMe still ends up in `add_multiple_nvme_bootdevices`. A NULL `boot_device` from the old
  fibre-channel/nvme-of tests is now guarded.
- `nvram_ofpath_for_disk` hard-codes `:1` for NVMe (the PReP is assumed to be partition 1; the install side uses the
  real number), so a PReP at partition 2 or higher gets a wrong entry. With more than one path the old
  `add_multiple_nvme_bootdevices` splitter/dual-port handling is bypassed for NVMe RAID members.
- Peer partition paths are built as `<peer><install suffix>` (`1` or `p1`); only names starting with `mpath` get
  `/dev/mapper/`. Mixed layouts (sd install, nvme peer: `/dev/nvme1n11`) or other DM aliases produce non-existent
  or wrong names; wrong names are caught by the PReP type check, a failure leads into issue 1.
- Data-loss review of the write path: writes only happen after `is_prep_partition()` returns true for the resolved
  GRUB device, and `grub_disk_write` range-checks against the partition, so a too-small peer PReP is rejected
  rather than overrun. Writing to a non-member disk or non-PReP partition was not found. Peer write failure is a
  warning only: the primary was written and the NVRAM update still runs (partial install is by design).
- Not verified: behaviour of the real `ofpathname` script for bare names (`sda`, `nvme0n1`) and for `dm-N`, and
  sysfs layouts on real PowerVM hardware; only the tree was read.

*Review agent: Claude Sonnet 5.5*

## G2: Core runtime security/correctness fixes (net/dns, relocator, video_fb, verifiers, compiler-rt)

**Commits:**

1. **b727e6fb5** - net/dns: Fix heap buffer overflow in check_name_real
2. **ec0408cc5** - lib/relocator: Fix out-of-bounds writes in free_subchunk()
3. **88a794ed2** - video/fb/video_fb: Clamp fill and blit sizes without integer wraparound
4. **70c79d227** - kern/verifiers: Clear grub_errno after successful in-place verification
5. **4bef369ac** - kern/compiler-rt: Fix argument order of __aeabi_memset

### Issues Found

1. grub-core/lib/relocator.c:free_subchunk (CHUNK_TYPE_LEFTOVER path, line `*subchu->extra->prev = ...`) -
   incomplete fix in commit ec0408cc5: NULL dereference of `subchu->extra` remains for LEFTOVER subchunks. `extra`
   is only assigned in malloc_in_range() when `typepre` is CHUNK_TYPE_REGION_START or CHUNK_TYPE_FIRMWARE, and
   `res->subchunks` comes from `grub_calloc()`, so a CHUNK_TYPE_LEFTOVER subchunk has `extra == NULL`. At
   grub-2.18-rc1 the same unguarded line already sat after the old pre/post blocks; LEFTOVER first hit the
   out-of-bounds memset and the NULL dereference was behind it. The commit removes the first fault but the LEFTOVER
   path it targets still dereferences NULL, so freeing a leftover subchunk (`grub_relocator_unload()`, or the
   malloc_in_range() out-of-memory rollback) still faults. Leftovers compile only for GRUB_MACHINE_EFI
   (include/grub/relocator_private.h), i.e. i386-efi and x86_64-efi. Not attacker-controlled; correctness defect.
   Fix: guard the unlink and free with `if (subchu->extra)` (only FIRMWARE subchunks own an extra block).

### Additional findings

- net/dns (commit 1): complete for the reported path. The new `ptr + 1 + *ptr > tail` test runs after the
  `ptr < tail` loop test and after the compression-pointer branch (which already checks `ptr + 1 >= tail`), so
  `*ptr` is readable and the label body `[ptr + 1, ptr + 1 + *ptr)` lies inside the packet before `grub_memcmp`,
  `grub_memchr` and `grub_memcpy`. A label ending exactly at `tail` is accepted, then the loop exits and returns 0.
  Compression pointers (target up to 16383 past `head`) are re-validated by `ptr < tail` at the next iteration;
  loops are bounded by `bytes_processed < tail - head + 2`. `get_name()` sizes the buffer from the first pass and
  the second pass writes the same amount (`*ptr + 1` per label, minus the trailing dot, plus NUL), so the output
  cannot overflow. Valid names are unaffected. Pre-existing and out of scope: the question/answer skip loops in
  `recv_hook` form `ptr` beyond `nb->tail` (not dereferenced; caught by the next `ptr >= nb->tail` /
  `ptr + 10 >= nb->tail` tests).
- lib/relocator (commit 2): the clamped bitmap loop is bounded (`off < to <= QUANT`, 4096 bits, array of 512
  bytes), the bit sense matches the allocator (1 = free), and `pre == post` is handled once. Pre-existing, nearby
  (reachability not verified):
  - (a) In the second pass of malloc_in_range(), `last_start` is only updated on REG_BEG_START/IN_REG_START and
    there is no `last_lo` (the first pass has one); REG_LEFTOVER_START does not update it. A LEFTOVER subchunk's
    `pre`/`post` are set from `events[last_start].leftover`, and `.leftover` shares a union with `.reg`, so they may
    not point at the leftover page (possibly stale/index 0). The commit assumes they do.
  - (b) A LEFTOVER subchunk with `size >= QUANT` and page-aligned start would be returned by
    `grub_relocator_firmware_free_region()` and then again by leftover_mark_free() -> check_leftover(); looks
    unlikely, since a fully free leftover page is normally already released.
  - A FIRMWARE subchunk strictly inside one page gets two structs (lo1, lo2) with the same `quantstart`; after
    `free_subchunk()` neither reaches 0xff (page never returned) and the range is free in both.
  - `check_leftover()` unlinks but never frees the struct; in the OOM branch that drops lo1/lo2, the new
    `extra_blocks` entry is freed while `tofree.extra` still points to it, so `free_subchunk(&tofree)` would use
    and free it again.
- video_fb (commit 3): `area_width - x` and the source-side subtractions are safe, because on every path to them
  `0 <= x < area_width` (fill_rect: guaranteed by the `x >= area_width` early return and the `x < 0` clamp;
  blit_source: by the new early return after the negative-coordinate adjustments) and `0 <= offset < source size`.
  `x + width` is invariant under the `offset < 0` / `x < 0` adjustments, so the unsigned `width += x` cannot wrap
  when the earlier `x + (int)width < 0` test passed. No other `x + width > limit` comparison remains in video_fb.c
  (scroll uses signed ints from checked values). Remaining, not changed: the early `x + (int)width < 0` /
  `offset + (int)width < 0` tests still cast an unsigned width to int, so widths >= 2^31 are silently treated as
  negative (nothing is drawn) and `x + (int)width` can overflow signed int (UB, wraps to the same early return in
  practice). No memory-safety effect; the commit message says hardening only.
- verifiers (commit 4): only `tpm` and `tpcm` set `.in_place`, so `grub_verify_in_place()` runs no authenticating
  verifier (sb, pgp, shim_lock, lockdown); real failures return non-zero before the new line, so Secure Boot /
  lockdown decisions are unchanged. The sole caller is `grub_initrd_load()` (loader/linux.c), which checks
  `status` and read errors before the call and tests `grub_errno` only on the failure path, so clearing a stale
  errno on entry masks nothing there. Effect: a failed TPM measurement with `tpm_fail_fatal` unset is now silent
  (only a `tpm` debug line), consistent with `grub_file_open()`. The exempt early return does not clear errno, but
  no verifier ran there.
- compiler-rt (commit 5): the new signature `(void *s, size_t n, int c)` matches the RTABI order stated in the
  commit message (not verified against the ARM RTABI spec; not checkable from the tree), the wrapper calls
  `grub_memset (s, c, n)` (external, no recursion), and both headers were updated consistently; there are no
  in-tree callers of `__aeabi_memset`. Returning `void *` where the RTABI says `void` is harmless. Pre-existing gap
  (not verified against the toolchain): `__aeabi_memset4` / `__aeabi_memset8`, which clang can emit, are not
  provided, while `__aeabi_memclr4/8` and `__aeabi_memcpy4/8` are.
- Interaction with other groups: none; these files are not touched by G1, G3, G4 or G5.

*Review agent: Claude Sonnet 5.5*

## G3: XFS hardening (grub-core/fs/xfs.c)

**Commits:**
1. **1a340626b** - fs/xfs: Fix directory block leak on invalid entry
2. **2888e4461** - fs/xfs: Fix leak when growing the mount data fails
3. **c39480169** - fs/xfs: Use a 32-bit mask for the features2 check
4. **0aea76c2c** - fs/xfs: Reject invalid free entries in directory blocks
5. **0c69a3ac6** - fs/xfs: Check the extent list against the end of the node
6. **fb3c3fd4e** - fs/xfs: Check btree keys and pointers against their buffer
7. **dbb4d5d54** - fs/xfs: Make the btree walk terminate on corrupt levels
8. **eaf3caa95** - fs/xfs: Validate symlink size and report symlink read errors

All eight commits touch only `grub-core/fs/xfs.c` and match their messages.
For more details, see [release-2.18-rc2_G3_investigation.txt](https://gitlab.freedesktop.org/pvalena/grub/-/blob/main/reviews/release-2.18-rc2_G3_investigation.txt).

### Issues Found

No issues found.

### Additional findings

- Every new bound was checked against valid v4/v5 layouts (BMAP headers 24/72 bytes, root `fork_offset` 0 and
  non-zero, inline extents, inline symlinks, free entries ending at `end`) and against corrupt ones; no valid image
  is rejected.
- eaf3caa95 also adds a mount-time check in `grub_xfs_sb_valid()` rejecting `log2_inode < 8 || > 11`; XFS inodes are
  256..2048 bytes, so no valid image is affected (kernel limits from memory, not verified).
- features2 (c39480169): the field is a raw 32-bit value; the old 16-bit mask never tested the low 16 bits on
  little-endian hosts. The new mask matches the supported set (0x2, 0x8, 0x80, 0x200).
- BTREE-format symlinks now fail with "not supported yet" instead of silently returning NULL with no error; real
  symlinks are inline or extent format, so no valid image is affected.
- Pre-existing: the EXT-format symlink size in `grub_xfs_read_symlink()` is only checked for `< 0` and overflow, then
  `grub_malloc (size + 1)` and a read; a corrupt huge size over sparse extents can allocate and zero-fill that much
  (memory DoS from a corrupt image). The commit's "validate symlink size" bounds only the inline case. A 1024-byte
  kernel symlink limit would be a natural bound (not verified).
- Pre-existing, made easier to reach: the free-entry check admits `skiplen` 4..7 (valid is a multiple of 8, at least
  8), which misaligns `direntry`; `direntry->len` is then read as far as `end + 7` (beyond the buffer when `end` is
  the block end) before the `filename + len + 1 > end` test rejects it; the value is discarded.
- Hygiene: `grub_xfs_data.data_size` is still assigned in `grub_xfs_mount()` but no longer read anywhere.
- No other group touches `xfs.c`.

*Review agent: Claude Sonnet 5.5*

## G4: btrfs fixes (grub-core/fs/btrfs.c)

**Commits:**
1. **67a1aa13b** - fs/btrfs: Do not corrupt leaf descriptor when save_ref() fails to grow
2. **7d990bfd2** - fs/btrfs: Do not corrupt device table when find_device() fails to grow it
3. **4ca4977c1** - fs/btrfs: Fix out-of-bounds read in rebuild_raid5()
4. **863237048** - fs/btrfs: Fix chunk leak on error paths in grub_btrfs_read_logical()
5. **bcea38025** - fs/btrfs: Validate chunk stripe array against the real item size
6. **bd1ca913d** - fs/btrfs: Do not store next() result in a grub_err_t
7. **a32534884** - fs/btrfs: Fix dangling pointer and stale extent cache in extent_read()
8. **f861d9049** - fs/btrfs: Fix leaf descriptor leak in grub_btrfs_extent_read()

### Issues Found

No issues found.

### Additional findings

- Commit count: the range `grub-2.18-rc1..grub-2.18-rc2` has exactly 8 commits touching `btrfs.c`, all in this
  slice; the changelog's "9" does not match the range (82f7b676b "Bound tree traversal against crafted images"
  and a214f007d are already ancestors of rc1). An earlier candidate "Check return value of check_btrfs_header()"
  does not exist in the release: `--cmsg-grep check_btrfs_header` on rc2 finds no commit, and the callers in rc2
  (`next()` and `lower_bound()`) already test the result.
- Commit 1 also makes `next()` propagate the `save_ref()` failure, which was ignored before. The other `next()`
  callers in `grub_btrfs_dir()` and `grub_btrfs_extent_read()` test `r < 0`; three callers ignore the result
  (pre-existing, ignored before the release too): `find_pathname()` (twice) and the root-backref lookup. In the
  root-backref lookup and the first `find_pathname()` site a failure ends in FILE_NOT_FOUND; in the
  `find_pathname()` INODE_REF loop a failing `next()` (read error, or OOM when `save_ref()` grows) leaves
  `key_out` unchanged, ends the loop and returns success with a truncated path. The overflow branch of `save_ref()`
  returns `GRUB_ERR_OUT_OF_RANGE` without setting `grub_errno` (pre-existing); it needs 2^31 descriptor entries,
  so it is unreachable in practice.
- Pre-existing, not touched by the release: `raid56_read_retry()` can end with every stripe valid (first read of
  the wanted stripe failed transiently, retry succeeded). `rebuild_raid5()` then returns early ("all disks OK")
  without writing `dest`, and the caller reports success with `buf` unfilled. Needs a transient read error;
  RAID6 behaviour in the same situation was not verified. Also pre-existing (present at rc1): the `avail_stripes`
  limit (41, derived from the 2048-byte bootstrap mapping) is applied to chunks read from the chunk tree as well.
- Verification trail (free paths, stripe bounds per profile, RAID5/6 index math): see the link below.
- Interaction with other groups: none (btrfs.c only).

For more details, see [release-2.18-rc2_G4_investigation.txt](https://gitlab.freedesktop.org/pvalena/grub/-/blob/main/reviews/release-2.18-rc2_G4_investigation.txt).

*Review agent: Claude Sonnet 5.5*

## G5: Remaining filesystem fixes and build/tooling

**Commits:**
1. **b84114bf2** - fs/nilfs2: Fix integer overflow in symlink size handling
2. **0f00027a0** - fs/reiserfs: Fix symlink size overflow in grub_reiserfs_read_symlink()
3. **6b341628a** - fs/hfspluscomp: Check the compressed block index against the index size
4. **4e81b431d** - fs/ntfscomp: Fix out-of-bounds access in LZNT1 decompression
5. **6521c5e7b** - fs/ntfscomp: Propagate error for back-reference at block start
6. **77242a6da** - fs/bfs: Fix heap overflow in long-symlink read
7. **da6905e74** - fs/bfs: Fix buffer overflow and OOB read in read_bfs_attr ()
8. **71590506e** - fs/bfs: Fix off-by-one in double-indirect extent bounds
9. **e31d47f15** - fs/bfs: Reject corrupt btree key offsets
10. **9837e3a06** - fs/affs: Fix double-free and UAF of orig_node in iterate_dir ()
11. **c0994c627** - fs/affs: Avoid dangling dir->parent pointer in iterate_dir ()
12. **e90ef61f4** - fs/f2fs: Bound directory-entry name copies to the dentry block
13. **c5ec75e57** - efi: stub out __grub_efi_api when GRUB_UTIL is defined
14. **1e7fb8ac1** - bootstrap: Correct gnulib clone on sha256 vs sha1 difference
15. **f21deced6** - libgcrypt: Use grub_size_t in generated gcrypt.h
16. **da9f41c07** - Release 2.18~rc2

### Issues Found

No issues found.

All twelve filesystem fixes were checked against the full rc2 functions. Each does what its message says and
none rejects valid images. Details per area:

- nilfs2, reiserfs, bfs symlink: `grub_add()` into a `grub_size_t` detects truncation of the 64-bit on-disk size on
  32-bit builds. The read length and NUL offset are derived from the checked value (nilfs2 uses `sz - 1`; reiserfs
  rejects `node->size != len` first and then writes at `ret <= len < sz`; bfs uses `symsize`, which is known to fit).
  `i_size == 0` still works (1-byte allocation, empty string).
- hfspluscomp: `block >= compress_index_size` is checked before `compress_index[block]` is read, and the index
  holds one entry per 64 KiB block, so valid files never trip it. `tmp_buf` is freed on the new error path.
- ntfscomp (LZNT1): the top-of-loop test is now `copied >= 4096`, so the literal store `dest[copied++]` always has
  `copied < 4096` (old `>` allowed a store at `dest[4096]`). For back-references, `delta >= copied` rejects a source
  index `copied - delta - 1 < 0`, and `len > 4096 - copied` bounds the copy. For valid data both hold: a distance
  never exceeds the bytes already produced (the delta/length bit split is derived from `copied - 1`) and
  compressors do not emit a match past the 4 KiB chunk end (that last property is the spec convention, not
  verified against an external reference here). A chunk that decodes exactly to 4096 ends with `cnt == 0`, so
  the new top-of-loop check does not fire for it. The second commit makes the "nontext window empty" path return
  the error code instead of 0 (the caller `read_block` tests the return value, so the error was previously
  swallowed and the output left unwritten).
- bfs `read_bfs_attr`: lengths are now byte-swapped (`name_len` was compared unswapped before), element size is
  checked against `end - ptr` before the name compare and before advancing, the name match requires equal
  lengths, and the copy length is now `min (len, value_len)` (it was `max`, the actual heap overflow). The layout
  (`header + name + 3 + value + 1`) is unchanged, so valid attributes are still found.
- bfs double-indirect: `l1n >= nl1_entries` / `l2n >= nl2_entries` are the correct bounds. `l2n` is masked to the
  clamp used for `nl2_entries`, so full-sized valid L2 tables still pass. `nl1_entries == 0` is now rejected
  instead of reading `l1_entries[0]`.
- bfs btree: `iterate_in_b_tree` and `find_in_b_tree` reject `start > end` after clamping to `total_key_len`;
  `find_in_b_tree` now also clamps `start`. Valid nodes have monotonic offsets, so nothing changes for them.
  `node` is freed on both error returns.
- affs: `.` node is now handed to the hook and no longer also freed as `orig_node` (double free removed); `..` is
  a fresh node holding only `data`, `block` and `di.mtime` copied from the saved parent fields. `fshelp.c`
  (`find_file`) resolves `.` and `..` itself through its stack, so the `..` entry from `iterate_dir` is only used
  for listings (the `ls` hook reads `di.mtime`). The `has_parent` / `parent_block` / `parent_mtime` fields are set
  in `grub_affs_create_node` and cleared for the root in `grub_affs_mount`.
- f2fs: `slots = ceil (name_len / 8)` and `i + slots > ctx->max` guard the `ctx->filename[i]` copy (which spans
  consecutive 8-byte slots); a name ending exactly at the last slot passes. The check returns 0 (stops listing)
  instead of an error, consistent with the neighbouring `name_len` checks.

### Additional findings

- Build/tooling (c5ec75e57, 1e7fb8ac1, f21deced6, da9f41c07) is consistent with the messages; the release commit
  changes only the `AC_INIT` version string. bootstrap was not run; the gcrypt generated header is not in the tree
  (not verified).
- Pre-existing, bfs (AFS build): `read_b_node` sizes the node from 32-bit `count_keys` / `total_key_len` in
  `grub_size_t`. On 32-bit builds `count_keys * 10` can wrap to a small allocation while `iterate_in_b_tree` still
  loops `count_keys` times. Still present in rc2 and not covered by `e31d47f15`.
- Pre-existing, ntfscomp: 16-bit `cnt` wraps on a truncated token (bounded by the new `copied` checks); a short
  chunk leaves the tail of `dest` unwritten.
- Pre-existing, hfspluscomp, likely functional bug on valid images (line untouched by rc1..rc2):
  `hfsplus_read_compressed_real` computes `ts` with `pos & ~(HFSPLUS_COMPRESS_BLOCK_SIZE)`, which is `~65536`
  (clears only bit 16), not `~(SIZE - 1)`. `grub_zlib_decompress` returns the bytes actually produced (it stops
  when the stream ends), and the caller errors with "premature end of compressed" when that differs from `ts`.
  Valid file of size 200000, read in block 3 (`pos` 0x30000): mask gives 131072, `ts = min (65536, 68928)` =
  65536, but the real last block holds 3392 bytes, so the decompressor returns 3392 != 65536 and the read fails.
  Same for size 100000 at block 1 (`pos` 0x10000: mask gives 0, `ts` = 65536 vs 34464). Whenever the last
  partial block has an odd index the read fails; for an even last block, `ts = size - pos` is only right if `pos`
  is block-aligned, otherwise it is short by `pos % 65536` and the block tail in `cbuf` is not filled yet
  `cbuf_block` is set (not verified: whether callers can reach that with an unaligned `pos`). Fix: use
  `pos - pos % HFSPLUS_COMPRESS_BLOCK_SIZE`. Not verified against a real compressed HFS+ image.
- No overlap with G1-G4.

For more details, see [release-2.18-rc2_G5_investigation.txt](https://gitlab.freedesktop.org/pvalena/grub/-/blob/main/reviews/release-2.18-rc2_G5_investigation.txt).

*Review agent: Claude Sonnet 5.5*

## G6: Gap-hunt (items not covered by G1-G5)

**Commits:** Whole range (40 commits). Looked at in depth: **1e7fb8ac1** (bootstrap), **c5ec75e57** (efi api.h),
**f21deced6** (libgcrypt sed), **da9f41c07** (release / SBAT / NEWS), plus the full-diff to commit mapping.

For more details, see [release-2.18-rc2_G6_investigation.txt](https://gitlab.freedesktop.org/pvalena/grub/-/blob/main/reviews/release-2.18-rc2_G6_investigation.txt).

### Issues Found

No issues found.

### Additional findings

- Full-diff audit: the 40 commit diffs touch exactly the 26 files of the range diff (84 aggregate hunks, 95
  per-commit hunks; the difference is adjacent hunks merging), so no hunk lacks a commit. Method: file list and hunk
  count of `rtb diff --ref rc1..rc2` against the per-commit `rtb diff --ref C^..C`. History is linear (all 40 commits
  single-parent, confirmed by the adversarial check; rtb does not show parents). The "%Y merge-driver change" is in
  `1e7fb8ac1` and its message announces it; that commit also has unannounced gnulib-sync pieces (new default URL,
  copyright years, `scriptlibversion`), build-script only.
- bootstrap: `init.defaultObjectFormat=sha1` is set only on the `git init` + shallow-fetch path, the one taken with the
  sha1 `GNULIB_REVISION`; the plain clone, `GNULIB_REFDIR` clone, existing `gnulib/` and `GNULIB_SRCDIR` paths do not
  need it. It would fail the other way round if gnulib moved to sha256. Not run.
- efi/api.h: `__grub_efi_api` is only a function-pointer calling-convention attribute, so no struct layout changes.
  Host users (grub-emu `commands/file.c`, `tpcm_unit_test`, windows `platform.c`) use the same macro on both sides; no
  tool writes these structures into images; target builds are unchanged.
- libgcrypt sed: all `size_t` lines of `gcrypt.h.in`/`gcrypt-int.h` are covered (no bare `size_t` line); every includer
  has `grub/types.h` (directly or via `misc.h`/`crypto.h`) first; no plain `size_t` is left in them; the header is
  GRUB-internal.
- grub-install.c: the new block is inside `is_prep` (POWERPC_IEEE1275 only), so x86/EFI installs never reach it; all
  tools that include `osdep/platform.c` link `libgrubkern.a`, which supplies the helpers the new code uses.
- Release hygiene (facts): `GLOBAL_SBAT_LEVEL` is 7 at both tags (bump `0f04137b2` predates rc1); the range has no
  SBAT change although it contains memory-safety fixes, and the tree records no decision on one. NEWS is unchanged
  (last change "Release 2.16", heading still 2.16). No tests or docs were added; `docs/grub.texi` does not describe
  RAID/PReP peer installs or multi-path `boot-device`.
- Stale-cache observations (pre-existing; stale or wrong data only, no memory corruption; consequence on corrupt
  images):
  - ntfscomp: both `read_block (ctx, ctx->attr->sbuf, 1)` paths in `ntfscomp()` decode into `sbuf` while `save_pos`
    still names the previous block, so after a failed decode a later read of that block is served from the damaged
    buffer. `6521c5e7b` turns the former `return 0` (which then stored `save_pos = t` over undecoded data) into an
    error path, still without invalidating the cache. Fix: set `save_pos` to an unaligned value before decoding into
    `sbuf`, or decode into a temporary buffer.
  - ntfscomp: `t` is `grub_uint32_t` and `save_pos` is `grub_uint32_t`, so for compressed files of 4 GiB or more
    `save_pos` is truncated and a read at offset X can hit the cache holding the block at X + 4 GiB (silently wrong
    data).
  - hfspluscomp: on a failed `grub_zlib_decompress` into `node->cbuf`, `cbuf_block` still names the old block (it is
    set only on success), so a retry of that old block reads the damaged `cbuf`; more reachable given G5's
    `pos & ~65536` observation. Fix: set `cbuf_block = -1` before decompressing.
- Consumers of changed errors (xfs `read_symlink` via `fshelp.c`, ntfscomp, verifiers, video_fb) behave as G2-G5
  describe; no file is touched by two groups.

*Review agent: Claude Sonnet 5.5*
