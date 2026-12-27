# Original-media deletion (0.4.0)

Deletion is separate from import and always needs a second confirmation. Cancel is the default action. The confirmation freezes the selected originals and their source. Imported Mac copies are never passed to the deletion APIs.

## USB and mounted cards

`CardDeletion.prepare` snapshots the volume and every selected file, plus exact same-directory companions (WAV, LRF, LRV, and a JPEG's DNG). It makes no writes. `execute` checks the volume identity and all files before removing anything, then checks each file again before `unlinkat`. Directory traversal, symlinks, non-regular files and hard links are rejected. Operations use directory descriptors with `O_NOFOLLOW`; removal is never recursive. Failures report the originals and companion paths already removed. There is no rollback.

## Wireless

The file-management command and payload layout follow [Osmosis](https://github.com/KonradIT/osmosis), `CameraSession.kt`, `deleteFiles` / `deletePayload` (MIT). Each confirmed batch opens a fresh registered session, confirms playback, and reads complete pages for the selected stores before writing. Missing page counts, truncated lists, stalled cursors, missing handles, shared handles, panoramas and bursts fail closed.

One request is sent per original, using the actual manifest handle, not `cmdHandle`. The per-session request counter advances for each original. Replies require valid CRCs, camera-to-app routing, response flags and the exact command sequence. Status zero confirms deletion. A refusal stops the batch. A missing reply after ten seconds is **unknown**, never success, and is never retried. The session refuses subsequent deletion calls after an unknown result. The app disconnects after a wireless failure so reconnect starts from a fresh library.

File handles can be reused by cameras. Do not retry destructive operations automatically or infer success from an original being absent on the newest page.

## Validation

- 150 core tests passed on 2026-12-01, including synthetic-card deletion, companion scope, source mutation, symlink/path rejection, direct-folder export and loopback-camera deletion.
- Loopback tests cover sequential single-file requests, partial refusal, incomplete preflight and a lost acknowledgment with no retry (including a second API call).
- Native UI checked with a generated MP4/WAV pair: source name, original count, companion count and backup warning appeared in Chinese; cancel preserved both SHA-256 hashes. The import folder chooser still opens, and cancel leaves the saved destination unchanged.
- Real camera deletion has **not** been exercised. Pocket model and firmware compatibility still needs hardware validation with disposable, backed-up footage. No user media was deleted during development.
- This feature is available starting with the 0.4.0 preview. Importing files never triggers deletion.
