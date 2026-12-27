#!/usr/bin/python3
# Stands in for `codex app-server`, for test-voice.sh. The model decides how it behaves.
import json, sys

def tell(**line):
    print(json.dumps(line), flush=True)

how = {}
hello = False
for line in sys.stdin:
    ask = json.loads(line)
    method, number, params = ask["method"], ask.get("id"), ask.get("params", {})
    if method == "initialize":
        hello = params["capabilities"]["experimentalApi"] and params["clientInfo"]["name"] == "blouncher"
        tell(id=number, result={})
    elif method == "account/read":
        tell(id=number, result={"account": {"type": "chatgpt", "planType": "plus"}})
    elif method == "model/list":
        tell(id=number, result={"data": [{"model": "gpt-6-luna", "displayName": "GPT-6 Luna"}, {"model": "secret", "hidden": True}]})
    elif method == "thread/start":
        how = params
        # An older one doesn't know how to leave the user's own tools out.
        if how["model"] == "old" and "isolatedDynamicTools" in how: tell(id=number, error={"message": "unknown field"})
        else: tell(id=number, result={"thread": {"id": "t1"}})
    elif method == "turn/start":
        if how["model"] == "quit": sys.exit()
        if how["model"] == "limit":
            tell(id=number, result={})
            tell(method="turn/completed", params={"turn": {"status": "failed", "error": {"message": "You've hit your usage limit", "codexErrorInfo": "usageLimitExceeded"}}})
            continue
        good = hello and how["ephemeral"] and how["sandbox"] == "read-only" and how["baseInstructions"] == "rules" and params["threadId"] == "t1" and "<text>" in params["input"][0]["text"]
        tell(id=number, result={})
        for piece in (["Hel", "lo, ", "світе 👋"] if good else ["the request is wrong"]):
            tell(method="item/agentMessage/delta", params={"delta": piece})
        tell(method="turn/completed", params={"turn": {"status": "completed", "error": None}})
