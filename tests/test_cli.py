#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Local AI Copilot 离线回归测试（标准库 unittest，零第三方依赖，零网络）。

运行方式：
    python3 tests/test_cli.py

覆盖范围：
  - bin/ai  ：启动、TASKS 分流、explain/explain-web 路由、隐式输入拒绝、
              词条校验、DuckDuckGo/Wikipedia 解析（_curl 打桩）、以及用 127.0.0.1 临时
              HTTP 服务冒充 llama-server 的本地端到端测试。
  - bin/copilot.swift ：关键契约的静态源码检查（热键不变、主线程确认、
              默认本地 prompt、三服务告知、日志不含文本内容）。
  - README/SKILL：OWNER 占位修复与中英文网络/端点/迁移说明。

限制（未覆盖，不声称）：不编译 Swift、不进行 Mac 实机测试、不访问真实网络、
不读取真实用户目录（所有运行均把 USERPROFILE/HOME 重定向到临时目录内 fixtures，
并用回环黑洞代理兜底；重定向无法生效时测试直接 skip 而非读真实目录）。
"""
import ast
import http.server
import importlib.util
import inspect
import io
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from importlib.machinery import SourceFileLoader
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True  # 不在临时目录内留下 __pycache__

ROOT = Path(__file__).resolve().parent.parent
AI = ROOT / "bin" / "ai"
SWIFT = ROOT / "bin" / "copilot.swift"
README = ROOT / "README.md"
SKILL = ROOT / "SKILL.md"
TMP_ROOT = None
PYTHON = sys.executable  # 约定：用运行本测试的解释器（research runtime Python）

EXPLAIN_PROMPT = "FIXTURE_EXPLAIN_PROMPT"
EXPLAIN_TERM_PROMPT = "FIXTURE_EXPLAIN_TERM_PROMPT"


def setUpModule():
    global TMP_ROOT
    TMP_ROOT = Path(tempfile.mkdtemp(prefix="copilot-tests-"))


def tearDownModule():
    if TMP_ROOT is not None:
        shutil.rmtree(TMP_ROOT, ignore_errors=True)


def make_home(base: Path) -> Path:
    """在临时目录内构造隔离的假 HOME（含 fixture prompts），返回家目录路径。"""
    home = base / "home"
    prompts = home / "LocalAI" / "prompts"
    prompts.mkdir(parents=True, exist_ok=True)
    (prompts / "explain.md").write_text(EXPLAIN_PROMPT, encoding="utf-8")
    (prompts / "explain_term.md").write_text(EXPLAIN_TERM_PROMPT, encoding="utf-8")
    return home


def home_redirected(home: Path) -> bool:
    """安全闸：确认 expanduser("~") 确实解析到 fixture，否则宁可 skip 也不读真实目录。"""
    keys = ("USERPROFILE", "HOME")
    old = {k: os.environ.get(k) for k in keys}
    os.environ["USERPROFILE"] = str(home)
    os.environ["HOME"] = str(home)
    try:
        got = os.path.expanduser("~")
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
    return os.path.normcase(os.path.normpath(got)) == os.path.normcase(os.path.normpath(str(home)))


def isolated_env(home: Path, extra: dict = None) -> dict:
    """子进程环境：HOME 重定向到 fixture + 回环黑洞代理（离线兜底）。"""
    env = dict(os.environ)
    env["USERPROFILE"] = str(home)
    env["HOME"] = str(home)
    env["PYTHONIOENCODING"] = "utf-8"
    for k in ("http_proxy", "https_proxy", "HTTP_PROXY", "HTTPS_PROXY"):
        env[k] = "http://127.0.0.1:9"  # 回环黑洞：即使被测代码回退联网也无法外发
    env["no_proxy"] = "127.0.0.1,localhost"
    env["NO_PROXY"] = "127.0.0.1,localhost"
    if extra:
        env.update(extra)
    return env


def load_ai_module(home: Path):
    """进程内以 fixture HOME 导入 bin/ai（先经安全闸验证重定向生效）。"""
    if not home_redirected(home):
        raise unittest.SkipTest("expanduser 无法重定向到 fixture，拒绝以真实用户目录运行被测代码")
    keys = ("USERPROFILE", "HOME")
    old = {k: os.environ.get(k) for k in keys}
    os.environ["USERPROFILE"] = str(home)
    os.environ["HOME"] = str(home)
    try:
        loader = SourceFileLoader("ai_cli_under_test", str(AI))
        spec = importlib.util.spec_from_loader("ai_cli_under_test", loader)
        mod = importlib.util.module_from_spec(spec)
        loader.exec_module(mod)
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v
    return mod


class TreeTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="t_", dir=TMP_ROOT))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self._old_cwd = os.getcwd()
        os.chdir(self.tmp)  # 相对路径判定基于临时目录，确定性且不触真实目录
        self.addCleanup(os.chdir, self._old_cwd)

    def require_redirect(self, home: Path):
        if not home_redirected(home):
            self.skipTest("expanduser 无法重定向到 fixture，跳过以避免读取真实用户目录")

    def run_ai(self, argv, home: Path, stdin_text=None, extra_env=None):
        self.require_redirect(home)
        return subprocess.run(
            [PYTHON, "-X", "utf8", str(AI)] + argv,
            input=stdin_text, capture_output=True,
            encoding="utf-8", errors="replace",
            env=isolated_env(home, extra_env), timeout=60)


class TestStartup(TreeTestCase):
    """启动回归：原 bug 为 _cfg = load_cfg() 在 load_cfg 定义之前执行 → NameError。"""

    def test_module_imports_cleanly(self):
        home = make_home(self.tmp)
        mod = load_ai_module(home)
        self.assertTrue(hasattr(mod, "main"))
        self.assertIn(str(home).replace("\\", "/"), mod.PROMPTS.replace("\\", "/"))

    def test_load_cfg_defined_before_first_call(self):
        src = AI.read_text(encoding="utf-8")
        self.assertLess(src.index("def load_cfg"), src.index("_cfg = load_cfg()"),
                        "load_cfg 仍在定义前被调用")

    def test_help_subprocess(self):
        home = make_home(self.tmp)
        r = self.run_ai(["--help"], home)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Usage", r.stdout)
        self.assertIn("explain-web", r.stdout)

    def test_menu_lists_local_and_web_explain(self):
        home = make_home(self.tmp)
        r = self.run_ai([], home, stdin_text="")  # 无参数进菜单，stdin 空 → EOF 退出
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("解释(本地)", r.stdout)
        self.assertIn("名词解释(显式联网", r.stdout)
        self.assertIn("[net]", r.stdout)

    def test_unknown_task_fails(self):
        home = make_home(self.tmp)
        r = self.run_ai(["no-such-task"], home)
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("未知任务", r.stderr)


class TestTaskRouting(TreeTestCase):
    """分流回归：explain 走本地 explain.md；explain-web 才联网；TASKS 无重复键。"""

    def setUp(self):
        super().setUp()
        self.home = make_home(self.tmp)
        self.mod = load_ai_module(self.home)

    def test_tasks_ast_no_duplicate_keys(self):
        tree = ast.parse(AI.read_text(encoding="utf-8"))
        tasks = None
        for node in tree.body:
            if isinstance(node, ast.Assign) and any(getattr(t, "id", None) == "TASKS" for t in node.targets):
                tasks = node.value
        self.assertIsInstance(tasks, ast.Dict, "未找到 TASKS 字面量")
        keys = [k.value for k in tasks.keys if isinstance(k, ast.Constant)]
        self.assertEqual(len(keys), len(set(keys)), f"TASKS 存在重复键: {keys}")
        mapping = {}
        for k, v in zip(tasks.keys, tasks.values):
            if isinstance(k, ast.Constant) and isinstance(v, ast.Tuple):
                mapping[k.value] = [e.value for e in v.elts if isinstance(e, ast.Constant)]
        self.assertEqual(mapping.get("explain", [])[:2], ["explain.md", False])
        self.assertEqual(mapping.get("explain-web", [])[:2], ["explain_term.md", "web"])

    def test_explain_routes_local(self):
        mod = self.mod
        calls = []
        mod.chat = lambda cfg, url, model, system, user, **kw: calls.append((url, model, system, user))
        mod.gather_context = lambda term: (_ for _ in ()).throw(
            AssertionError("本地 explain 不得触发联网检索"))
        with mock.patch.object(sys, "argv", ["ai", "explain", "你好世界"]):
            mod.main()
        self.assertEqual(len(calls), 1)
        url, model, system, user = calls[0]
        self.assertEqual(system, EXPLAIN_PROMPT)
        self.assertEqual(user, "你好世界")
        self.assertEqual(url, "http://127.0.0.1:8000")

    def test_explain_keeps_pipe_input_local(self):
        """兼容性：本地任务仍允许管道输入（限制只针对联网路径）。"""
        mod = self.mod
        calls = []
        mod.chat = lambda cfg, url, model, system, user, **kw: calls.append((system, user))
        with mock.patch.object(sys, "argv", ["ai", "explain"]), \
             mock.patch.object(sys, "stdin", io.StringIO("管道文本\n")):
            mod.main()
        self.assertEqual(calls, [(EXPLAIN_PROMPT, "管道文本")])

    def test_explain_web_routes_network(self):
        mod = self.mod
        gathered, calls = [], []
        mod.gather_context = lambda term: gathered.append(term) or "CTX_DATA"
        mod.chat = lambda cfg, url, model, system, user, **kw: calls.append((system, user))
        with mock.patch.object(sys, "argv", ["ai", "explain-web", "CRISPR"]):
            mod.main()
        self.assertEqual(gathered, ["CRISPR"])
        self.assertEqual(len(calls), 1)
        system, user = calls[0]
        self.assertEqual(system, EXPLAIN_TERM_PROMPT)
        self.assertIn("名词：CRISPR", user)
        self.assertIn("CTX_DATA", user)

    def test_run_web_explain_never_uses_get_input(self):
        src = inspect.getsource(self.mod.run_web_explain)
        self.assertNotIn("get_input", src, "explain-web 不得回退文件/管道/剪贴板隐式输入")


class TestWebInputGuard(TreeTestCase):
    """explain-web 拒绝隐式输入与非法词条（单行短词、拒绝本地文件路径）。"""

    def setUp(self):
        super().setUp()
        self.home = make_home(self.tmp)
        self.mod = load_ai_module(self.home)
        self.gathered = []
        self.mod.gather_context = lambda term: self.gathered.append(term) or "X"
        self.chats = []
        self.mod.chat = lambda *a, **k: self.chats.append(a)

    def run_cli(self, argv, stdin_text=None):
        patches = [mock.patch.object(sys, "argv", argv)]
        if stdin_text is not None:
            patches.append(mock.patch.object(sys, "stdin", io.StringIO(stdin_text)))
        for p in patches:
            p.start()
            self.addCleanup(p.stop)
        self.mod.main()

    def test_no_arg_exits_before_any_implicit_input(self):
        # 管道有数据、剪贴板子进程被监视：任何隐式输入尝试都会让测试失败
        with mock.patch("subprocess.run",
                        side_effect=AssertionError("隐式子进程(剪贴板/curl)被触发")):
            with self.assertRaises(SystemExit) as cm:
                self.run_cli(["ai", "explain-web"], stdin_text="CRISPR\n")
        self.assertIn("用法", str(cm.exception.code))
        self.assertEqual(self.gathered, [])
        self.assertEqual(self.chats, [])

    def test_validate_term_matrix(self):
        v = self.mod.validate_web_term
        self.assertEqual(v("  CRISPR  "), "CRISPR")
        secret = self.tmp / "secret.txt"
        secret.write_text("敏感内容", encoding="utf-8")
        bad = [
            "",                    # 空
            "   ",                 # 纯空白
            "line1\nline2",        # 多行
            "x" * 200,             # 过长
            str(secret),           # 已存在文件（绝对路径）
            "secret.txt",          # 已存在文件（相对路径，cwd=临时目录）
            "~/Documents/x.txt",   # 家目录路径
            "/etc/passwd",         # 绝对路径
            "a/b",                 # 含路径分隔符
            "C:\\example\\y.txt", # Windows 绝对路径
        ]
        for term in bad:
            with self.subTest(term=term[:40]):
                with self.assertRaises(SystemExit):
                    v(term)
        self.assertEqual(self.gathered, [])

    def test_explain_web_file_arg_refused_via_cli(self):
        secret = self.tmp / "secret.txt"
        secret.write_text("敏感内容", encoding="utf-8")
        with self.assertRaises(SystemExit):
            self.run_cli(["ai", "explain-web", str(secret)])
        self.assertEqual(self.gathered, [])
        self.assertEqual(self.chats, [])

    def test_explain_web_pipe_subprocess_refused(self):
        r = self.run_ai(["explain-web"], self.home, stdin_text="CRISPR\n")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("用法", r.stderr)


class TestWebHelpersOffline(TreeTestCase):
    """联网辅助函数的离线单测（_curl 打桩）：回归 ddg_snippets 的 re 名称错误。"""

    def setUp(self):
        super().setUp()
        self.mod = load_ai_module(make_home(self.tmp))

    def test_ddg_snippets_parses_without_nameerror(self):
        html = ('<div class="result results_links"> result__snippet"> '
                '<a href="https://example.com">A fairly long snippet text here for testing</a> tail')
        self.mod._curl = lambda url, timeout=12, proxy=True: html if "duckduckgo" in url else ""
        out = self.mod.ddg_snippets("test")
        self.assertIn("【搜索1】", out)
        self.assertIn("A fairly long snippet text here for testing", out)

    def test_wiki_summary_parses(self):
        payload = json.dumps({"title": "T", "extract": "EXTRACT_TEXT"})
        self.mod._curl = lambda url, timeout=12, proxy=True: payload if "wikipedia" in url else ""
        out = self.mod.wiki_summary("term")
        self.assertIn("EXTRACT_TEXT", out)
        self.assertIn("Wikipedia", out)


class TestLocalEndToEnd(TreeTestCase):
    """离线端到端：127.0.0.1 临时 HTTP 服务冒充 llama-server，跑通 ai explain 全链路。"""

    def test_explain_local_end_to_end(self):
        home = make_home(self.tmp)
        self.require_redirect(home)
        received = {}

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                n = int(self.headers.get("Content-Length", 0) or 0)
                received["payload"] = json.loads(self.rfile.read(n) or b"{}")
                body = ('data: {"choices":[{"delta":{"content":"MOCK_ANSWER"}}]}\n\n'
                        'data: [DONE]\n\n').encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args):
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        port = server.server_address[1]
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)

        (home / "LocalAI" / "config.json").write_text(json.dumps({
            "text_url": f"http://127.0.0.1:{port}",
            "text_model": "fixture-model",
        }), encoding="utf-8")

        # 代理环境指向 mock 自身：无论 urllib 直连还是走代理，请求都落到 mock
        mock_url = f"http://127.0.0.1:{port}"
        r = self.run_ai(["explain", "你好"], home, extra_env={
            "http_proxy": mock_url, "https_proxy": mock_url,
            "HTTP_PROXY": mock_url, "HTTPS_PROXY": mock_url,
        })
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("MOCK_ANSWER", r.stdout)
        payload = received.get("payload", {})
        self.assertEqual(payload.get("model"), "fixture-model")
        msgs = payload.get("messages", [])
        self.assertEqual(msgs[0]["content"], EXPLAIN_PROMPT)  # system 来自 explain.md
        self.assertEqual(msgs[1]["content"], "你好")


class TestSwiftContracts(TreeTestCase):
    """copilot.swift 关键契约的静态源码检查（不编译 Swift，不声称 Mac 实机测试）。"""

    @classmethod
    def setUpClass(cls):
        cls.src = SWIFT.read_text(encoding="utf-8")

    def slice_func(self, header: str) -> str:
        start = self.src.index(header)
        ends = [x for x in (self.src.find("\nfunc ", start + 1),
                            self.src.find("\nenum ", start + 1)) if x != -1]
        end = min(ends) if ends else len(self.src)
        return self.src[start:end]

    def test_hotkey_s_unchanged(self):
        self.assertRegex(self.src, r"\(5,\s*UInt32\(kVK_ANSI_S\)\)")
        self.assertIn("RegisterEventHotKey(kc, UInt32(controlKey | optionKey)", self.src)

    def test_confirm_panel_main_thread_and_choices(self):
        body = self.slice_func("func confirmExplainMode")
        self.assertIn("DispatchQueue.main.async", body)  # 主线程展示确认
        self.assertIn("nonactivatingPanel", body)         # 不抢焦点，确认后仍能抓取选区
        for title in ("本地解释", "联网检索一次", "取消"):
            self.assertIn(title, body)
        for svc in ("Wikipedia", "DuckDuckGo", "PubMed"):  # 告知 3 个服务
            self.assertIn(svc, body)

    def test_s_key_confirms_before_work(self):
        body = self.slice_func("func trigger(hotkeyID: Int) {")
        self.assertIn("hotkeyID == 5", body)
        self.assertLess(body.index("confirmExplainMode"), body.index("runTask"),
                        "S 键必须先确认再执行")
        self.assertIn("case .cancel", body)

    def test_default_local_prompt_selection(self):
        self.assertIn('5: ("explain.md"', self.src)  # TASKS 默认本地 prompt
        trig = self.slice_func("func trigger(hotkeyID: Int) {")
        self.assertIn('file: "explain.md"', trig)       # 本地分支
        self.assertIn('file: "explain_term.md"', trig)   # 联网分支
        self.assertIn("needsWeb: true", trig)
        self.assertEqual(self.src.count("needsWeb: true"), 1, "仅显式联网分支可置真")

    def test_web_lookup_guarded_by_choice(self):
        idx = self.src.index("gatherContext(term: sel)")
        window = self.src[max(0, idx - 800):idx]
        self.assertIn("guard sel.count <= 50", window)
        self.assertIn("rangeOfCharacter(from: .newlines)", window)
        self.assertIn("if needsWeb", window, "gatherContext 必须受 needsWeb 保护")

    def test_no_sensitive_content_in_logs(self):
        for i, line in enumerate(self.src.splitlines(), 1):
            if "logLine(" in line and "func logLine" not in line:
                for bad in ("preview", "errMsg", "sel.prefix", "\\(sel)"):
                    self.assertNotIn(bad, line, f"第 {i} 行日志仍包含文本内容: {line.strip()}")
        self.assertNotIn("preview=[", self.src)


class TestDocs(TreeTestCase):
    def test_owner_replaced(self):
        for p in (README, SKILL):
            t = p.read_text(encoding="utf-8")
            self.assertNotIn("github.com/OWNER", t, f"{p.name} 仍含 OWNER 占位符")
            self.assertIn("Potato-AI0815", t, f"{p.name} 缺少 Potato-AI0815")

    def test_network_endpoints_migration_bilingual(self):
        for name, p in (("README", README), ("SKILL", SKILL)):
            t = p.read_text(encoding="utf-8")
            self.assertIn("127.0.0.1:8000", t, f"{name} 未说明默认推理端点")
            self.assertIn("explain-web", t, f"{name} 未说明 explain-web 联网命令")
            self.assertRegex(t, r"联网|网络", f"{name} 缺少中文网络说明")
            self.assertRegex(t, r"[Nn]etwork", f"{name} 缺少英文网络说明")
            self.assertRegex(t, r"迁移|[Mm]igration", f"{name} 缺少迁移说明")


if __name__ == "__main__":
    unittest.main(verbosity=2)
