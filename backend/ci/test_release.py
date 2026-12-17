"""用临时目录模拟服务控制，不停止线上进程。"""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import release


class ReleaseTests(unittest.TestCase):
    def test_unhealthy_release_restores_old_version(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            live, old = root / 'live', root / 'previous'
            live.mkdir()
            (live / 'old').touch()
            (root / 'app').mkdir()
            with patch.object(release, 'LIVE', live), patch.object(release, 'PREV', old), \
                    patch.object(release, 'service') as service, \
                    patch.object(release, 'healthy', side_effect=[False, True]):
                with self.assertRaisesRegex(RuntimeError, 'Readiness failed'):
                    release.activate(root)
                self.assertTrue((live / 'old').is_file())
                self.assertEqual([c.args[0] for c in service.call_args_list],
                                 ['stop', 'start', 'stop', 'start'])

    def test_missing_migration_blocks_publish(self):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            (folder / '003_skipped.sql').touch()
            with self.assertRaisesRegex(RuntimeError, 'missing migration'):
                release.migrations(folder)


if __name__ == '__main__':
    unittest.main()
