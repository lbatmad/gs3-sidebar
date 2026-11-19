import { mkdtempSync, realpathSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

// The caller owns the root; only our unique child is ever removed.
export function createFixtures() {
  const root = realpathSync(process.env.GS3_PROFILE_SOCKET_DIR || tmpdir());
  // mkdtemp adds six characters. Include the longest socket name used by either harness.
  const longest = join(root, 'g3-XXXXXX', `gs3-profile-${process.getuid()}-native.sock`);
  if (Buffer.byteLength(longest, 'utf8') >= 104) {
    throw new Error('fixture socket path must be under 104 UTF-8 bytes; choose a shorter GS3_PROFILE_SOCKET_DIR or TMPDIR');
  }
  const scratch = mkdtempSync(join(root, 'g3-'));
  return { scratch, socketBase: scratch, cleanup: () => rmSync(scratch, { recursive: true, force: true }) };
}
