"""No real login or network access. Simulate a provider on local stdin/stdout."""
from pathlib import Path
import json
import os
import signal
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
BRIDGE = ROOT / "Resources/account_bridge.py"
sys.path.insert(0, str(ROOT / "Resources"))
import account_bridge as bridge

SERVER = r'''#!/usr/bin/env python3
import json, sys, time, os
def send(**row):
    print(json.dumps(row),flush=True)
if sys.argv[1] == "models":
    print("gemini-example-low  Gemini Example (Low)\ngemini-example-high  Gemini Example (High)")
    sys.exit()
assert sys.argv[1] == "app-server"
scenario = os.environ["CASE"]
for line in sys.stdin:
    event = json.loads(line)
    op = event["method"]
    params = event["params"]
    with open(os.environ["LOG"],"a") as f:
        print(json.dumps(event),file=f)
    out = {}
    if op == "initialized": continue
    if op == "account/read":
        out = {"account":{"type":"apiKey" if scenario=="key" else "chatgpt"}}
    if op == "model/list":
        if "cursor" in params:
            out = {"data":[{"model":"mini","inputModalities":["text"]}]}
        else:
            out = {"data":[{"hidden":True,"model":"hidden"},{"model":"main","displayName":"GPT Example","isDefault":True,
                  "supportedReasoningEfforts":[{"reasoningEffort":v} for v in ["medium","xhigh","low"]]}],"nextCursor":"next"}
    if op == "thread/start":
        out = {"thread":{"id":"one"},"model":params["model"]}
    if op == "turn/start":
        if scenario=="error":
            send(id=event["id"],error={"message":"quota exceeded"})
            continue
        def notify(method,**kwargs):
            send(method=method,params={"threadId":"one","turnId":"two",**kwargs})
        send(id=event["id"],result={"turn":{"id":"two"}})
        notify("item/started",item={"type":"agentMessage","id":"unused","phase":"commentary"})
        notify("item/agentMessage/delta",itemId="unused",delta="ignored")
        notify("item/agentMessage/delta",itemId="item",delta="Ответ ")
        if scenario=="slow":
            time.sleep(5)
        notify("item/agentMessage/delta",itemId="item",delta="42")
        notify("item/completed",item={"id":"item","type":"agentMessage","text":"Ответ 42."})
        notify("turn/completed",turn={"id":"two","status":"completed"})
        continue
    send(id=event["id"],result=out)
'''


class ProtocolTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.folder = Path(temp.name)
        self.fake = self.folder / "codex"
        self.fake.write_text(SERVER)
        self.fake.chmod(0o700)
        self.log = self.folder / "log"

    def begin(self, mode="ask", case="ok"):
        self.log.write_text("")
        return subprocess.Popen([sys.executable,"-I","-B","-X","utf8","-u",str(BRIDGE),mode,str(self.fake)],
            env=dict(os.environ, CASE=case, LOG=str(self.log)), text=True,
            stdout=subprocess.PIPE, stdin=subprocess.PIPE)

    def calls(self, method):
        return [r["params"] for r in map(json.loads,self.log.read_text().splitlines()) if r["method"]==method]

    def invoke(self, mode="ask", case="ok", **overrides):
        with self.begin(mode,case) as p:
            req={"model":"","prompt":"Реши №2","system":"Без лишнего","effort":"low",**overrides}
            out,_=p.communicate(json.dumps(req)+"\n",timeout=6)
        return list(map(json.loads,out.splitlines()))

    def test_models(self):
        rows=self.invoke("list")[0]["models"]
        self.assertEqual([r["id"] for r in rows],["main","mini"])
        self.assertEqual(rows[0]["efforts"],["low","medium","xhigh"])
        self.assertTrue(rows[0]["vision"])
        self.assertFalse(rows[1]["vision"])
        self.assertFalse(self.calls("turn/start"))

    def test_google(self):
        self.assertEqual(self.invoke("google")[0]["models"][1]["title"],"Gemini Example (High)")
        self.assertEqual(bridge.google_catalog("\x1b[32mgemini-demo\x1b[0m  Demo\n")[0]["id"],"gemini-demo")

    def test_depth(self):
        for setting,want in [("low","low"),("medium","medium"),("high","xhigh")]:
            result=self.invoke(effort=setting)
            self.assertEqual(self.calls("turn/start")[0]["effort"],want)
            self.assertEqual(result[0]["meta"]["effort"],want)
            self.assertEqual("".join(r.get("delta","") for r in result),"Ответ 42.")
            self.assertTrue(result[-1]["done"])
        self.assertEqual(bridge.resolve_effort("high",["medium"]),"medium")
        self.assertEqual(bridge.resolve_effort("low",["minimal","medium"]),"minimal")
        self.assertEqual(bridge.resolve_effort("medium",["minimal","high"]),"high")

    def test_image(self):
        self.invoke(image="/example/screen.jpg")
        t=self.calls("thread/start")[0]
        self.assertTrue(t["ephemeral"])
        self.assertEqual(t["sandbox"],"read-only")
        self.assertEqual(self.calls("turn/start")[0]["input"][1]["type"],"localImage")
        self.assertIn("error",self.invoke(model="mini",image="file.jpg")[0])
        self.assertFalse(self.calls("turn/start"))

    def test_no_key(self):
        self.assertIn("error",self.invoke("list",case="key")[0])
        self.assertFalse(self.calls("turn/start"))

    def test_errors_never_resubmit(self):
        self.assertEqual(self.invoke(case="error")[-1]["error"],"quota exceeded")
        self.assertEqual(len(self.calls("turn/start")),1)
        self.assertIn("error",self.invoke(model="old")[0])
        self.assertFalse(self.calls("turn/start"))

    def test_incremental_and_cancel(self):
        with self.begin(case="slow") as p:
            p.stdin.write('{"system":"test","prompt":"now","effort":"low"}\n')
            p.stdin.flush()
            self.assertIn("meta",json.loads(p.stdout.readline()))
            self.assertEqual(json.loads(p.stdout.readline())["delta"],"Ответ ")
            self.assertIsNone(p.poll())
            p.send_signal(signal.SIGTERM)
            p.wait(3)
            self.assertFalse(Path(self.calls("thread/start")[0]["cwd"]).exists())


if __name__ == "__main__":
    unittest.main()

