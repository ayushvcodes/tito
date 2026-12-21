"""A pretend ACP agent for tests: answers like a real one, and tries what Tito must refuse."""
import json
import sys

pending = {}
next_id = [1000]


def send(message):
    sys.stdout.write(json.dumps(message) + "\n")
    sys.stdout.flush()


def ask(method, params):
    next_id[0] += 1
    send({"jsonrpc": "2.0", "id": next_id[0], "method": method, "params": params})
    while True:
        reply = json.loads(sys.stdin.readline())
        if reply.get("id") == next_id[0]:
            return reply


def update(session, body):
    send({"jsonrpc": "2.0", "method": "session/update", "params": {"sessionId": session, "update": body}})


model = ["fake-small"]
for line in sys.stdin:
    msg = json.loads(line)
    method, params, mid = msg.get("method"), msg.get("params") or {}, msg.get("id")
    if method == "initialize":
        send({"jsonrpc": "2.0", "id": mid, "result": {"protocolVersion": 1, "agentCapabilities": {}, "authMethods": []}})
    elif method == "session/new":
        send({"jsonrpc": "2.0", "id": mid, "result": {"sessionId": "s1", "configOptions": [
            {"id": "model", "name": "Model", "category": "model", "type": "select", "currentValue": "fake-small",
             "options": [{"value": "fake-small", "name": "Fake Small"}, {"value": "fake-large", "name": "Fake Large"}]}]}})
    elif method == "session/set_config_option":
        model[0] = params["value"]
        send({"jsonrpc": "2.0", "id": mid, "result": {"configOptions": []}})
    elif method == "session/prompt":
        s = params["sessionId"]
        update(s, {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": "Let me look. "}})
        update(s, {"sessionUpdate": "tool_call", "toolCallId": "t1", "title": "Read client.ts", "kind": "read"})
        inside = ask("fs/read_text_file", {"sessionId": s, "path": params["prompt"][0]["text"].split("|")[1]})
        outside = ask("fs/read_text_file", {"sessionId": s, "path": "/etc/hosts"})
        perm = ask("session/request_permission", {"sessionId": s, "toolCall": {"toolCallId": "t2", "title": "Edit client.ts", "kind": "edit"},
                                                  "options": [{"optionId": "yes", "name": "Allow", "kind": "allow_once"},
                                                              {"optionId": "no", "name": "Reject", "kind": "reject_once"}]})
        answer = "Matches ({}): read {} chars inside; outside refused: {}; edit answer: {}".format(
            model[0], len(inside.get("result", {}).get("content", "")), "error" in outside,
            perm["result"]["outcome"].get("optionId"))
        for word in answer.split(" "):
            update(s, {"sessionUpdate": "agent_message_chunk", "content": {"type": "text", "text": word + " "}})
        update(s, {"sessionUpdate": "usage_update", "used": 1200, "size": 200000, "cost": {"amount": 0.0042, "currency": "USD"}})
        send({"jsonrpc": "2.0", "id": mid, "result": {"stopReason": "end_turn", "usage": {"inputTokens": 1000, "outputTokens": 50}}})
    elif mid is not None:
        send({"jsonrpc": "2.0", "id": mid, "error": {"code": -32601, "message": "no " + str(method)}})
