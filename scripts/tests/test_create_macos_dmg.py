import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "create-macos-dmg"


class CreateMacOSDmgTests(unittest.TestCase):
    def test_disk_image_creation(self):
        cases = (
            ("busy-once", 0, 2),
            ("always-busy", 1, 3),
            ("permission-denied", 2, 1),
        )
        for mode, status, attempts in cases:
            with self.subTest(mode=mode), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                source = root / "source folder"
                source.mkdir()
                dist = root / "dist"
                dist.mkdir()
                destination = dist / "Folio.dmg"
                hdiutil = root / "hdiutil"
                hdiutil.write_text(r'''#!/usr/bin/env bash
set -eu
image=${!#}
if [[ -e "$image" ]]; then
    echo "A partial image is still present" >&2
    exit 9
fi
printf 'attempt\n' >> "$ATTEMPTS"
if [[ "$MODE" == permission-denied ]]; then
    echo "hdiutil: create failed - Permission denied" >&2
    exit 2
fi
if [[ "$MODE" == always-busy || $(wc -l < "$ATTEMPTS") -eq 1 ]]; then
    printf 'partial\n' > "$image"
    echo "hdiutil: create failed - Resource busy" >&2
    exit 1
fi
printf 'image\n' > "$image"
''')
                hdiutil.chmod(0o755)
                sleep = root / "sleep"
                sleep.write_text("#!/usr/bin/env bash\nexit 0\n")
                sleep.chmod(0o755)
                log = root / "attempts"
                env = dict(os.environ, PATH=f"{root}{os.pathsep}{os.environ['PATH']}",
                           ATTEMPTS=str(log), MODE=mode)
                result = subprocess.run(["bash", SCRIPT, source, destination],
                                        env=env, capture_output=True, text=True)

                self.assertEqual(result.returncode, status, result.stderr)
                self.assertEqual(len(log.read_text().splitlines()), attempts)
                if status == 0:
                    self.assertEqual(destination.read_text(), "image\n")
                    self.assertEqual(list(dist.iterdir()), [destination])
                else:
                    self.assertEqual(list(dist.iterdir()), [])
