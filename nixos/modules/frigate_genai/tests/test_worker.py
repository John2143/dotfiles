"""Regression: worker mode registration matches the single-call pipeline —
the dispatcher owns DrainWorkflow and intake, the triggers worker owns
GenAIWorkflow, the LLM queue owns the describe activities, and the agent-loop
modes are gone.

Regression: SIGTERM drains Temporal workers instead of being ignored by PID 1
(_install_stop_signal_handlers, _run_until_stopped)."""

import asyncio
import os
import re
import signal
import sys
import unittest
from pathlib import Path

_PARENT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
if _PARENT not in sys.path:
    sys.path.insert(0, _PARENT)

from frigate_genai.worker import _install_stop_signal_handlers, _run_until_stopped
from frigate_genai import worker as _worker

# Upper bound on any wait; only reached when a regression would hang.
_HANG_TIMEOUT = 3.0


class WorkerModeRegistrationTests(unittest.TestCase):
    def setUp(self):
        self.code = (Path(__file__).parent.parent / "worker.py").read_text()

    def test_dispatcher_owns_drain_intake_and_admission(self):
        block = _block_after(self.code, "if mode == \"dispatcher\":", 22)
        self.assertIn("DrainWorkflow", block)
        self.assertIn("PendingSceneWorkflow", block)
        for activity in ("collect_scenes_activity", "admit_scenes_activity",
                         "gate_status_activity", "finish_drain_activity",
                         "genai_paused_activity", "label_only_activity"):
            self.assertIn(activity, block, f"{activity} missing from the dispatcher worker")

    def test_triggers_owns_the_description_workflow(self):
        block = _block_after(self.code, "if mode == \"triggers\":", 12)
        self.assertIn("GenAIWorkflow", block)
        self.assertNotIn("AgentSessionWorkflow", block)
        # record_result must be callable on the workflow's own queue.
        core = _block_after(self.code, "core_activities = [", 8)
        self.assertIn("record_result_activity", core)
        # The weak-output retry is queued through the backlog from the scene's
        # own queue, so it must be callable there.
        self.assertIn("enqueue_retry_activity", core)

    def test_scene_search_attributes_are_registered(self):
        block = _block_after(self.code, "search_attributes={", 14)
        self.assertIn('"ScenePriority"', block)
        self.assertIn('"SceneLabels"', block)
        self.assertIn("INDEXED_VALUE_TYPE_KEYWORD", block)

    def test_llm_queue_owns_the_model_activities(self):
        block = _block_after(self.code, "elif mode == \"genai-ollama\":", 12)
        for activity in ("run_describe_scene", "pick_keyframes_activity", "crop_detection_activity"):
            self.assertIn(activity, block)

    def test_cloud_and_agent_modes_are_gone(self):
        for gone in ("genai-gemini", "AgentSessionWorkflow", "SubAgentWorkflow",
                     "run_genai_turn_activity", "init_agent_state_activity"):
            self.assertNotIn(gone, self.code)


class DrainQueueRoutingTests(unittest.TestCase):
    """A workflow's activities must be registered on a queue somebody polls.

    Regression: DrainWorkflow moved to genai-dispatcher while its activities
    were still scheduled on genai-tasks, so every drain failed with
    "Activity function genai_paused is not registered on this worker".
    """

    def setUp(self):
        self.root = Path(__file__).parent.parent
        self.drain = (self.root / "workflows" / "drain.py").read_text()
        self.pending = (self.root / "workflows" / "pending.py").read_text()
        self.genai = (self.root / "workflows" / "genai.py").read_text()

    def test_drain_is_dispatcher_only_and_starts_no_children(self):
        self.assertIn("task_queue=DISPATCHER_TASK_QUEUE", self.drain)
        self.assertNotIn("task_queue=TASK_QUEUE", self.drain)
        # Scenes are started by the collect and admission activities now.
        self.assertNotIn("start_child_workflow", self.drain)

    def test_the_child_scene_runs_on_the_workflow_queue(self):
        block = _block_after(self.pending, "start_child_workflow(", 8)
        self.assertIn("task_queue=TASK_QUEUE", block)
        self.assertEqual(self.pending.count("task_queue=TASK_QUEUE"), 1)

    def test_genai_retries_through_the_backlog_after_cleanup(self):
        # Built by concatenation so a grep for the removed flag stays clean.
        self.assertNotIn("skip" + "_frames", self.genai)
        self.assertNotIn("start_child_workflow", self.genai)
        # Compare call sites, not the import lines.
        cleanup = self.genai.index("cleanup_cancelled_activity,")
        self.assertGreater(self.genai.index("enqueue_retry_activity,"), cleanup)


def _block_after(code: str, marker: str, line_count: int) -> str:
    lines = code.splitlines()
    for i, line in enumerate(lines):
        if marker in line:
            return "\n".join(lines[i : i + line_count])
    raise AssertionError(f"Marker {marker!r} not found")


class _FakeWorker:
    """Stand-in for temporalio.worker.Worker with its shutdown semantics:
    shutdown() stops polling (ends run()) and then waits for run() to return
    normally. On a worker whose run() raised it therefore never completes, as
    temporalio's shutdown-complete event is only set at the end of a clean run."""

    def __init__(self, crash: bool = False):
        self._crash = crash
        self._poll_stopped = asyncio.Event()
        self.running = asyncio.Event()
        self.run_returned = asyncio.Event()
        self.shutdown_calls = 0

    async def run(self) -> None:
        if self._crash:
            raise RuntimeError("boom")
        self.running.set()
        await self._poll_stopped.wait()
        self.run_returned.set()

    async def shutdown(self) -> None:
        self.shutdown_calls += 1
        self._poll_stopped.set()
        await self.run_returned.wait()


class GracefulShutdownTests(unittest.TestCase):
    """async_main runs its workers through _run_until_stopped with the event
    from _install_stop_signal_handlers; SIGTERM must end in a drained exit."""

    async def _within(self, aw, what: str, timeout: float = _HANG_TIMEOUT):
        try:
            return await asyncio.wait_for(aw, timeout)
        except TimeoutError:
            self.fail(f"{what} did not finish within {timeout}s")

    def test_stop_shuts_down_every_running_worker_once(self):
        async def scenario():
            workers = [_FakeWorker(), _FakeWorker()]
            stop = asyncio.Event()
            task = asyncio.create_task(_run_until_stopped(workers, stop))
            for w in workers:
                await self._within(w.running.wait(), "worker start")
            self.assertFalse(task.done(), "returned before stop was set")
            self.assertEqual([w.shutdown_calls for w in workers], [0, 0])

            stop.set()
            await self._within(task, "_run_until_stopped after stop")
            self.assertEqual([w.shutdown_calls for w in workers], [1, 1])
            self.assertTrue(all(w.run_returned.is_set() for w in workers),
                            "returned before every worker's run() drained")

        asyncio.run(scenario())

    def test_crashed_worker_error_propagates_without_shutting_it_down(self):
        """No stop signal: the crash alone ends the run. The healthy worker is
        drained; the crashed one is skipped, since shutdown() on it never
        returns and would wedge the pod until SIGKILL instead of restarting."""
        async def scenario():
            healthy, crashed = _FakeWorker(), _FakeWorker(crash=True)
            with self.assertRaisesRegex(RuntimeError, "^boom$"):
                await self._within(
                    _run_until_stopped([healthy, crashed], asyncio.Event()),
                    "_run_until_stopped after a worker crash",
                )
            self.assertEqual(healthy.shutdown_calls, 1)
            self.assertTrue(healthy.run_returned.is_set())
            self.assertEqual(crashed.shutdown_calls, 0)

        asyncio.run(scenario())

    def test_no_workers_waits_for_stop(self):
        """mqtt-listener and dashboard modes run no Temporal worker: the call
        must keep the process alive until stop, then return."""
        async def scenario():
            stop = asyncio.Event()
            task = asyncio.create_task(_run_until_stopped([], stop))
            for _ in range(5):
                await asyncio.sleep(0)
            self.assertFalse(task.done(), "returned without a stop signal")

            stop.set()
            await self._within(task, "_run_until_stopped([]) after stop")

        asyncio.run(scenario())

    def test_sigterm_and_sigint_set_stop_event(self):
        """Delivers a real signal to this process. A fallback Python handler is
        installed first so a missing loop handler fails the test rather than
        killing the test runner; prior handlers are restored afterwards."""
        delivered: list[int] = []

        async def scenario(sig: int):
            loop = asyncio.get_running_loop()
            stop = _install_stop_signal_handlers(loop)
            try:
                self.assertFalse(stop.is_set())
                os.kill(os.getpid(), sig)
                await self._within(stop.wait(), f"stop event after {sig.name}", timeout=1.0)
            finally:
                for s in (signal.SIGTERM, signal.SIGINT):
                    loop.remove_signal_handler(s)

        for sig in (signal.SIGTERM, signal.SIGINT):
            with self.subTest(signal=sig.name):
                previous = {s: signal.getsignal(s) for s in (signal.SIGTERM, signal.SIGINT)}
                try:
                    for s in previous:
                        signal.signal(s, lambda signum, frame: delivered.append(signum))
                    asyncio.run(scenario(sig))
                finally:
                    for s, handler in previous.items():
                        signal.signal(s, handler)
                self.assertEqual(delivered, [], "signal bypassed the loop handler")


class DashboardWatermarkTests(unittest.TestCase):
    """The dashboard can move the intake cursor to now, behind the same admin
    gate as the pause toggles, and the page sends the bearer token with every
    mutating call (an unauthenticated POST is 401 at the gate)."""

    def setUp(self):
        self.code = (Path(__file__).parent.parent / "worker.py").read_text()

    def test_page_has_the_reset_button(self):
        self.assertIn('onclick="resetWatermark(this)"', self.code)
        self.assertIn("async function resetWatermark(btn)", self.code)
        self.assertIn('id="wm-label"', self.code)

    def test_reset_writes_now_to_the_watermark(self):
        block = _block_after(self.code, 'elif self.path == "/api/reset-watermark":', 8)
        self.assertIn("time.time()", block)
        self.assertIn("save_watermark(now)", block)

    def test_reset_needs_confirmation_in_the_page(self):
        block = _block_after(self.code, "async function resetWatermark(btn)", 3)
        self.assertIn("confirm(", block)

    def test_reset_and_every_mutation_go_through_the_admin_gate(self):
        post = _block_after(self.code, "def do_POST(self):", 3)
        self.assertIn("self._authorized()", post)
        # no mutating call may bypass the token helper
        for bare in ('fetch("/reprocess/"', 'fetch("/api/pause", {method:"POST"})',
                     'fetch("/api/genai-pause", {method:"POST"})',
                     'fetch("/api/reset-watermark"'):
            self.assertNotIn(bare, self.code, f"{bare} would be 401'd by the gate")

    def test_watermark_reads_without_the_gate(self):
        block = _block_after(self.code, 'elif self.path == "/api/watermark":', 6)
        self.assertIn("load_watermark()", block)
        self.assertNotIn("_authorized", block)


class _FakeAuthResponse:
    def __init__(self, status, email=None, user=None):
        self.status = status
        self.headers = {}
        if email:
            self.headers["X-Auth-Request-Email"] = email
        if user:
            self.headers["X-Auth-Request-User"] = user


class DashboardSsoTests(unittest.TestCase):
    """The dashboard accepts an oauth2-proxy session as an admin door.

    The identity is decided by asking the proxy with the browser's own cookie,
    never by trusting a header: a pod in the same namespace can type a header,
    it cannot sign the proxy's cookie.
    """

    def setUp(self):
        self.code = (Path(__file__).parent.parent / "worker.py").read_text()
        self._env = dict(os.environ)

    def tearDown(self):
        os.environ.clear()
        os.environ.update(self._env)

    def _patch_urlopen(self, behaviour):
        from unittest import mock
        return mock.patch("urllib.request.urlopen", behaviour)

    def test_no_cookie_or_no_proxy_url_means_no_identity(self):
        os.environ.pop("OAUTH2_AUTH_URL", None)
        self.assertIsNone(_worker._sso_identity("", "cameras.john2143.com", "/"))
        os.environ["OAUTH2_AUTH_URL"] = ""
        self.assertIsNone(_worker._sso_identity("sid=abc", "h", "/"))
        os.environ["OAUTH2_AUTH_URL"] = "http://proxy/oauth2/auth"
        self.assertIsNone(_worker._sso_identity("", "h", "/"))

    def test_the_proxy_answer_is_the_identity(self):
        os.environ["OAUTH2_AUTH_URL"] = "http://proxy/oauth2/auth"
        seen = {}

        def fake(req, timeout=None):
            seen["cookie"] = req.get_header("Cookie")
            seen["host"] = req.get_header("X-forwarded-host")
            return _FakeAuthResponse(202, email="John@John2143.com")

        with self._patch_urlopen(fake):
            ident = _worker._sso_identity("sid=abc", "cameras.john2143.com", "/api/pause")
        self.assertEqual(ident, "john@john2143.com")
        self.assertEqual(seen["cookie"], "sid=abc")
        self.assertEqual(seen["host"], "cameras.john2143.com")

    def test_username_is_used_when_the_proxy_sends_no_email(self):
        os.environ["OAUTH2_AUTH_URL"] = "http://proxy/oauth2/auth"
        with self._patch_urlopen(lambda req, timeout=None: _FakeAuthResponse(202, user="john")):
            self.assertEqual(_worker._sso_identity("sid=abc", "h", "/"), "john")

    def test_rejection_and_errors_fail_closed(self):
        os.environ["OAUTH2_AUTH_URL"] = "http://proxy/oauth2/auth"
        for answer in (lambda req, timeout=None: _FakeAuthResponse(401),
                       lambda req, timeout=None: _FakeAuthResponse(202),
                       lambda req, timeout=None: (_ for _ in ()).throw(OSError("down"))):
            with self._patch_urlopen(answer):
                self.assertIsNone(_worker._sso_identity("sid=abc", "h", "/"))

    def test_allowlist_narrows_sso_when_set(self):
        os.environ.pop("GENAI_ADMIN_USERS", None)
        self.assertTrue(_worker._sso_allowed("anyone@example.com"))
        os.environ["GENAI_ADMIN_USERS"] = " John@John2143.com , other@x "
        self.assertTrue(_worker._sso_allowed("john@john2143.com"))
        self.assertFalse(_worker._sso_allowed("family@example.com"))

    def test_gate_takes_the_session_as_a_second_door(self):
        gate = _block_after(self.code, "def _authorized(self) -> bool:", 40)
        self.assertIn("self._sso_ident()", gate)
        self.assertIn("_sso_allowed(ident)", gate)
        self.assertIn("compare_digest", gate)
        # a session that is signed in but not allowlisted is 403, not 401
        self.assertIn("403", gate)

    def test_session_ignores_a_cross_origin_post(self):
        block = _block_after(self.code, "def _sso_ident(self)", 16)
        self.assertIn("Origin", block)
        self.assertIn("urlsplit(origin).hostname", block)
        self.assertIn("self.headers.get(\"Cookie\", \"\")", block)

    def test_page_never_sends_a_token_before_trying_the_session(self):
        block = _block_after(self.code, "async function apiPost(path)", 8)
        self.assertIn('fetch(path, {method:"POST"})', block)
        self.assertNotIn("Authorization", block.split("r.status !== 401")[0])

    def test_page_offers_sign_in_instead_of_a_prompt_on_a_proxied_host(self):
        self.assertIn("function signIn()", self.code)
        self.assertIn('"/oauth2/start?rd="', self.code)
        self.assertIn('id="who"', self.code)
        self.assertIn("loadWhoami();", self.code)

    def test_whoami_is_read_without_the_gate(self):
        block = _block_after(self.code, 'elif self.path == "/api/whoami":', 22)
        self.assertIn("self._sso_ident()", block)
        self.assertNotIn("_authorized", block)

    def test_whoami_claims_sso_only_when_the_proxy_vouched(self):
        # A configured proxy on a host that bypasses it (the LAN name) must
        # keep the token prompt rather than offer /oauth2/start, which 404s.
        block = _block_after(self.code, 'elif self.path == "/api/whoami":', 30)
        self.assertIn('"sso": via == "sso"', block)



if __name__ == "__main__":
    unittest.main()
