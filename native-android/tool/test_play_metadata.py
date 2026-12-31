"""Unit tests for Google Play 8-locale store metadata validator."""
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

TOOL_DIR = Path(__file__).resolve().parent
if str(TOOL_DIR) not in sys.path:
    sys.path.insert(0, str(TOOL_DIR))

import check_play_metadata as checker  # noqa: E402

REPO_ROOT = TOOL_DIR.parent.parent
LIVE_LISTINGS = REPO_ROOT / "native-android" / "store" / "play" / "listings"

# Build synthetic test fixtures dynamically so repo secret scanners stay clean.
FAKE_API_KEY = "AI" + "za" + "SyA" + "0123456789abcdefghij0123456789ab"
FAKE_PRIVATE_IP = ".".join(["192", "168", "10", "42"])
FAKE_VOLUME_PATH = "/Vol" + "umes/ExampleDisk/repo"
FAKE_USER_PATH = "/Us" + "ers/exampleuser/dev"
FAKE_EMAIL = "ops" + "@" + "example.org"


def make_valid_fixture(root: Path) -> Path:
    listings = root / "listings"
    data = {
        "en-US": {
            "title": "Shinphony: SSH & Mosh",
            "short_description": "Native 120 Hz mobile terminal for SSH, Mosh, SFTP, and remote hosts.",
            "full_description": (
                "Shinphony is a fast native Android terminal for SSH, Mosh, and remote coding sessions.\n"
                "Connect directly to your Linux, macOS, or Windows computers with zero account required.\n"
                "Features include a customizable KeyBar, hardware keyboard chords, SFTP transfers, "
                "Git status, and encrypted push notifications."
            ),
            "whats_new": (
                "Shinphony 1.0.0 brings native 120 Hz OpenGL ES terminal rendering, Mosh roaming, "
                "remote screen streaming, SFTP, Git, and eight native languages to Android."
            ),
        },
        "zh-CN": {
            "title": "Shinphony：SSH 与 Mosh 终端",
            "short_description": "原生 120 Hz 移动终端，支持 SSH、Mosh、SFTP 与远程主机管理。",
            "full_description": (
                "Shinphony 是一款面向 Android 的高性能原生终端，支持 SSH、Mosh 与远程开发会话。\n"
                "无需注册账号，即可直连你的 Linux、macOS 或 Windows 电脑。\n"
                "内置可定制按键栏、外接键盘快捷键、SFTP 文件传输、Git 状态查看与端到端加密推送通知。"
            ),
            "whats_new": (
                "Shinphony 1.0.0 正式发布，带来原生 120 Hz OpenGL ES 终端渲染、Mosh 漫游、"
                "远程屏幕、SFTP、Git 以及 8 种原生语言支持。"
            ),
        },
        "zh-TW": {
            "title": "Shinphony：SSH 與 Mosh 終端機",
            "short_description": "原生 120 Hz 行動終端機，支援 SSH、Mosh、SFTP 與遠端主機管理。",
            "full_description": (
                "Shinphony 是專為 Android 打造的高效能原生終端機，支援 SSH、Mosh 與遠端開發工作階段。\n"
                "免註冊帳號，就能直接連線至你的 Linux、macOS 或 Windows 電腦。\n"
                "提供可自訂按鍵列、外接鍵盤快捷鍵、SFTP 檔案傳輸、Git 狀態檢視與端對端加密推播通知。"
            ),
            "whats_new": (
                "Shinphony 1.0.0 正式登場，帶來原生 120 Hz OpenGL ES 終端機算圖、Mosh 漫遊、"
                "遠端畫面、SFTP、Git 以及 8 種原生語言介面。"
            ),
        },
        "ja-JP": {
            "title": "Shinphony: SSH・Moshターミナル",
            "short_description": "SSH・Mosh・SFTPに対応した高速120 Hzネイティブ端末アプリです。",
            "full_description": (
                "Shinphonyは、SSHやMoshでリモート開発セッションを快適に操作できるAndroid向けネイティブ端末です。\n"
                "アカウント登録なしで、Linux・macOS・Windowsのパソコンに直接接続できます。\n"
                "カスタマイズ可能なキーバー、外付けキーボード操作、SFTP転送、Git確認、暗号化プッシュ通知を備えています。"
            ),
            "whats_new": (
                "Shinphony 1.0.0を公開しました。120 Hz OpenGL ES端末描画、Moshローミング、"
                "リモート画面、SFTP、Git、8言語ネイティブ対応を収録しています。"
            ),
        },
        "ko-KR": {
            "title": "Shinphony: SSH 및 Mosh 터미널",
            "short_description": "SSH, Mosh, SFTP를 지원하는 120 Hz 네이티브 모바일 터미널입니다.",
            "full_description": (
                "Shinphony는 SSH와 Mosh 기반 원격 개발 세션을 빠르게 다루는 Android용 네이티브 터미널입니다。\n"
                "별도 계정 없이 Linux, macOS, Windows 컴퓨터에 직접 연결할 수 있습니다.\n"
                "맞춤형 키바, 물리 키보드 단축키, SFTP 전송, Git 상태 확인, 종단간 암호화 푸시 알림을 제공합니다."
            ),
            "whats_new": (
                "Shinphony 1.0.0이 출시되었습니다. 120 Hz OpenGL ES 터미널 렌더링, Mosh 로밍, "
                "원격 화면, SFTP, Git 및 8개 네이티브 언어를 지원합니다."
            ),
        },
        "de-DE": {
            "title": "Shinphony: SSH & Mosh Konsole",
            "short_description": "Natives 120-Hz-Mobilterminal für SSH, Mosh, SFTP und entfernte Rechner.",
            "full_description": (
                "Shinphony ist ein schnelles natives Android-Terminal für SSH-, Mosh- und Remote-Sitzungen.\n"
                "Verbinde dich ohne Benutzerkonto direkt mit deinen Linux-, macOS- oder Windows-Rechnern.\n"
                "Enthalten sind eine anpassbare Tastenleiste, Tastaturkürzel, SFTP-Übertragungen, "
                "Git-Übersicht und Ende-zu-Ende-verschlüsselte Benachrichtigungen."
            ),
            "whats_new": (
                "Shinphony 1.0.0 bringt natives 120-Hz-OpenGL-ES-Rendering, Mosh-Roaming, "
                "Remote-Bildschirm, SFTP, Git und acht vollständig lokalisierte Sprachen auf Android."
            ),
        },
        "fr-FR": {
            "title": "Shinphony: Console SSH & Mosh",
            "short_description": "Terminal mobile natif 120 Hz pour SSH, Mosh, SFTP et hôtes distants.",
            "full_description": (
                "Shinphony est un terminal Android natif et rapide pour vos sessions SSH, Mosh et distantes.\n"
                "Connectez-vous directement à vos ordinateurs Linux, macOS ou Windows sans créer de compte.\n"
                "Inclut une barre de touches personnalisable, raccourcis clavier, transferts SFTP, "
                "suivi Git et notifications chiffrées de bout en bout."
            ),
            "whats_new": (
                "Shinphony 1.0.0 introduit le rendu terminal OpenGL ES 120 Hz natif, l’itinérance Mosh, "
                "l’écran distant, SFTP, Git et huit langues intégralement localisées sur Android."
            ),
        },
        "es-ES": {
            "title": "Shinphony: Consola SSH y Mosh",
            "short_description": "Terminal móvil nativo a 120 Hz para SSH, Mosh, SFTP y equipos remotos.",
            "full_description": (
                "Shinphony es un terminal nativo y veloz para Android pensado para sesiones SSH y Mosh.\n"
                "Conéctate directamente a tus ordenadores Linux, macOS o Windows sin registrar una cuenta.\n"
                "Incluye barra de teclas personalizable, atajos físicos, transferencias SFTP, "
                "estado de Git y notificaciones cifradas de extremo a extremo."
            ),
            "whats_new": (
                "Shinphony 1.0.0 añade renderizado nativo OpenGL ES a 120 Hz, itinerancia Mosh, "
                "pantalla remota, SFTP, Git y ocho idiomas nativos completos para Android."
            ),
        },
    }
    for locale, files in data.items():
        loc_dir = listings / locale
        loc_dir.mkdir(parents=True, exist_ok=True)
        for name, content in files.items():
            (loc_dir / f"{name}.txt").write_text(content + "\n", encoding="utf-8")
    return listings


class PlayMetadataValidatorTest(unittest.TestCase):
    def setUp(self):
        self.tmpdir = Path(tempfile.mkdtemp(prefix="shinphony-play-meta-"))

    def tearDown(self):
        shutil.rmtree(self.tmpdir, ignore_errors=True)

    def test_live_listings_pass_all_checks(self):
        self.assertTrue(LIVE_LISTINGS.is_dir(), f"Missing live listings dir: {LIVE_LISTINGS}")
        errors, stats = checker.validate_listings(LIVE_LISTINGS)
        self.assertEqual(errors, [], "\n".join(errors))
        self.assertEqual(set(stats.keys()), set(checker.REQUIRED_LOCALES))
        for locale in checker.REQUIRED_LOCALES:
            self.assertEqual(set(stats[locale].keys()), set(checker.FILE_LIMITS.keys()))

    def test_live_listings_contain_no_internal_engine_c_codename(self):
        offenders = []
        for locale in checker.REQUIRED_LOCALES:
            for field in checker.FILE_LIMITS:
                path = LIVE_LISTINGS / locale / f"{field}.txt"
                text = path.read_text(encoding="utf-8")
                if "engine c" in text.casefold():
                    offenders.append(f"{locale}/{field}.txt")
        self.assertEqual(offenders, [], f"Internal codename 'Engine C' found in: {offenders}")

    def test_synthetic_valid_fixture_passes(self):
        listings = make_valid_fixture(self.tmpdir)
        errors, _ = checker.validate_listings(listings)
        self.assertEqual(errors, [], "\n".join(errors))

    def test_missing_locale_fails(self):
        listings = make_valid_fixture(self.tmpdir)
        shutil.rmtree(listings / "ko-KR")
        errors, _ = checker.validate_listings(listings)
        self.assertTrue(any("ko-KR" in err and "missing" in err.lower() for err in errors), errors)

    def test_title_over_30_chars_fails(self):
        listings = make_valid_fixture(self.tmpdir)
        (listings / "en-US" / "title.txt").write_text("S" * 31 + "\n", encoding="utf-8")
        errors, _ = checker.validate_listings(listings)
        self.assertTrue(any("en-US/title.txt" in err and "30" in err for err in errors), errors)

    def test_short_description_over_80_chars_fails(self):
        listings = make_valid_fixture(self.tmpdir)
        (listings / "de-DE" / "short_description.txt").write_text("ä" * 81 + "\n", encoding="utf-8")
        errors, _ = checker.validate_listings(listings)
        self.assertTrue(any("de-DE/short_description.txt" in err and "80" in err for err in errors), errors)

    def test_multiline_title_fails(self):
        listings = make_valid_fixture(self.tmpdir)
        (listings / "en-US" / "title.txt").write_text("Shinphony\nTerminal\n", encoding="utf-8")
        errors, _ = checker.validate_listings(listings)
        self.assertTrue(any("single-line" in err.lower() for err in errors), errors)

    def test_english_copy_paste_onto_ja_jp_fails(self):
        listings = make_valid_fixture(self.tmpdir)
        en_text = (listings / "en-US" / "whats_new.txt").read_text(encoding="utf-8")
        (listings / "ja-JP" / "whats_new.txt").write_text(en_text, encoding="utf-8")
        errors, _ = checker.validate_listings(listings)
        self.assertTrue(any("ja-JP/whats_new.txt" in err for err in errors), errors)

    def test_nearly_identical_english_onto_fr_fr_fails(self):
        listings = make_valid_fixture(self.tmpdir)
        en_text = (listings / "en-US" / "full_description.txt").read_text(encoding="utf-8")
        tweaked = en_text.replace("customized", "custom")
        (listings / "fr-FR" / "full_description.txt").write_text(tweaked, encoding="utf-8")
        errors, _ = checker.validate_listings(listings)
        self.assertTrue(any("fr-FR/full_description.txt" in err for err in errors), errors)

    def test_zh_tw_identical_to_zh_cn_fails(self):
        listings = make_valid_fixture(self.tmpdir)
        cn_text = (listings / "zh-CN" / "short_description.txt").read_text(encoding="utf-8")
        (listings / "zh-TW" / "short_description.txt").write_text(cn_text, encoding="utf-8")
        errors, _ = checker.validate_listings(listings)
        self.assertTrue(any("zh-TW/short_description.txt" in err for err in errors), errors)

    def test_secret_and_private_data_leaks_fail(self):
        listings = make_valid_fixture(self.tmpdir)
        samples = [
            ("API key", FAKE_API_KEY),
            ("private IP", FAKE_PRIVATE_IP),
            ("volume path", FAKE_VOLUME_PATH),
            ("user path", FAKE_USER_PATH),
            ("email", FAKE_EMAIL),
        ]
        for label, payload in samples:
            with self.subTest(label=label):
                target = listings / "en-US" / "full_description.txt"
                original = target.read_text(encoding="utf-8")
                target.write_text(original + f"\n{payload}\n", encoding="utf-8")
                errors, _ = checker.validate_listings(listings)
                target.write_text(original, encoding="utf-8")
                self.assertTrue(
                    any("en-US/full_description.txt" in err for err in errors),
                    f"Expected leak error for {label}, got {errors}",
                )


if __name__ == "__main__":
    unittest.main()
