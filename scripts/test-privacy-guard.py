"""Regression tests for the privacy release gate; no Android SDK or network required."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
PKG = 'app/src/main/kotlin/io/github/mangi/eta'
IMPORT = 'import io.github.mangi.eta.ui.screens.account.rememberRetained'
URL = 'https://github.com/mixedscene/MapleCode-Privacy-Build/releases/latest/download/update.json'


class PrivacyGuardTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='privacy-guard-test-')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.privacy = self.root / 'privacy'
        self.source = self.root / 'source'
        (self.privacy / 'scripts').mkdir(parents=True)
        (self.privacy / 'patches').mkdir()
        shutil.copyfile(REPO / 'scripts/privacy-guard.sh', self.privacy / 'scripts/privacy-guard.sh')
        shutil.copyfile(REPO / 'patches/guard-allowlist.txt', self.privacy / 'patches/guard-allowlist.txt')
        self.write(f'{PKG}/data/account/MapleAccountRepository.kt',
                   'MutableStateFlow<MapleAccountState>(MapleAccountState.SignedOut)\n')
        self.write(f'{PKG}/data/update/AppUpdateStore.kt', 't3 = { null }\n')
        self.write(f'{PKG}/data/update/AppUpdateChecker.kt', f'const val URL = "{URL}"\n')
        self.write(f'{PKG}/ui/app/AgentAppRoot.kt', 'updateStore.checkAtLaunch()\n')
        self.write('app/build.gradle.kts', '// fixture\n')
        self.reference = f'{PKG}/Existing.kt'
        self.write(self.reference, 'MapleAccountRepository.state\n')
        self.baseline = self.privacy / 'patches/guard-baseline.txt'
        self.baseline.write_text(f'{self.reference}\tMapleAccountRepository.state\n', encoding='utf-8', newline='\n')

    def write(self, name, text):
        path = self.source / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding='utf-8', newline='\n')

    def guard(self, *args, passes=True):
        result = subprocess.run(['bash', str(self.privacy / 'scripts/privacy-guard.sh'),
                                 str(self.source), *args], capture_output=True, text=True, encoding='utf-8')
        if passes:
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        else:
            self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
        return result

    def test_reviewed_reference_passes(self):
        self.guard()

    def test_three_reviewed_imports_pass(self):
        for name in ['PluginDetailSheet', 'PluginInstallDialog', 'PluginMarketSourceSheet']:
            self.write(f'{PKG}/ui/screens/plugins/{name}.kt', IMPORT + '\n')
        self.guard()

    def test_same_import_in_another_file_requires_review(self):
        self.write(f'{PKG}/NewScreen.kt', IMPORT + '\n')
        self.guard(passes=False)

    def test_other_account_import_in_allowlisted_file_is_blocked(self):
        self.write(f'{PKG}/ui/screens/plugins/PluginDetailSheet.kt',
                   'import io.github.mangi.eta.ui.screens.account.MapleAuthStore\n')
        self.guard(passes=False)

    def test_import_alias_requires_review(self):
        self.write(f'{PKG}/ui/screens/plugins/PluginDetailSheet.kt', IMPORT + ' as retained\n')
        self.guard(passes=False)

    def test_same_count_reference_replacement_is_blocked(self):
        self.write(self.reference, 'MapleAccountRepository.startDeviceLogin()\n')
        self.guard(passes=False)

    def test_duplicate_reference_is_blocked(self):
        self.write(self.reference, 'MapleAccountRepository.state\n' * 2)
        self.guard(passes=False)

    def test_new_xml_reference_is_blocked(self):
        self.write('app/src/main/res/values/test.xml', '<string name="url">https://mapleai.dev/</string>\n')
        self.guard(passes=False)

    def test_gradle_reference_is_blocked(self):
        self.write('app/build.gradle.kts', 'val endpoint = "https://mapleai.dev/"\n')
        self.guard(passes=False)

    def test_removing_a_reference_passes(self):
        self.write(self.reference, '// removed\n')
        self.guard()

    def test_indentation_and_line_moves_pass(self):
        self.write(self.reference, '\n    MapleAccountRepository.state  \n')
        self.guard()

    def test_t3_startup_is_blocked(self):
        self.write(f'{PKG}/ui/app/AgentAppRoot.kt', 'updateStore.checkAtLaunch()\nT3Repository.get(context)\n')
        self.guard(passes=False)

    def test_failed_assertion_does_not_overwrite_baseline(self):
        before = self.baseline.read_bytes()
        self.write(f'{PKG}/data/update/AppUpdateStore.kt', 't3 = { dangerous() }\n')
        self.guard('--update-baseline', passes=False)
        self.assertEqual(self.baseline.read_bytes(), before)

    def test_missing_required_file_is_blocked(self):
        (self.source / f'{PKG}/data/update/AppUpdateStore.kt').unlink()
        self.guard(passes=False)

    def test_missing_allowlist_is_blocked(self):
        (self.privacy / 'patches/guard-allowlist.txt').unlink()
        self.guard(passes=False)

    def test_unknown_argument_is_rejected(self):
        self.guard('--updat-baseline', passes=False)

    def test_manual_refresh_records_exact_new_reference(self):
        self.write(self.reference, 'MapleAccountRepository.state\nMapleAccountRepository.other\n')
        self.guard('--update-baseline')
        self.assertIn('\tMapleAccountRepository.other\n', self.baseline.read_text(encoding='utf-8'))
        self.guard()


if __name__ == '__main__':
    unittest.main(verbosity=2)
