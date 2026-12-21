"""Reads `claude -p --output-format stream-json --include-partial-messages` line by line, so
an answer appears in the app as it's written instead of all at once at the end."""

TOOL_WORDS = {
    "Read": "Reading a file",
    "Grep": "Searching the code",
    "Glob": "Searching the code",
    "Bash": "Looking at git history",
}


class StreamState:
    def __init__(self):
        self.text = ""          # the current message's text so far
        self.activity = None    # what the agent is doing right now, in plain words
        self.done = False
        self.error = None
        self.result = None      # the final result message: what the call used (see usage.py)
        # Each model request seen so far: {"model", "usage"}. If Claude Code is stopped before
        # its result, these are the only record of what the call used (usage.py estimates it).
        self.requests = []

    def feed(self, line):
        kind = line.get("type")
        if kind == "result":
            self.done = True
            self.result = line
            if line.get("is_error") or line.get("subtype") not in (None, "success"):
                self.error = "Claude stopped: {}".format(line.get("result") or line.get("subtype"))
            else:
                self.text = line.get("result", self.text)
            return
        if kind != "stream_event":
            return
        event = line.get("event") or {}
        etype = event.get("type")
        if etype == "message_start":
            # Text before a tool call is narration ("Let me look"); the answer is the last message.
            self.text = ""
            message = event.get("message") or {}
            self.requests.append({"model": message.get("model"), "usage": dict(message.get("usage") or {})})
        elif etype == "message_delta" and self.requests:
            # Output tokens grow as the message is written; the delta carries the running count.
            self.requests[-1]["usage"].update({k: v for k, v in (event.get("usage") or {}).items()
                                               if k in ("output_tokens", "input_tokens", "cache_read_input_tokens",
                                                        "cache_creation_input_tokens")})
        elif etype == "content_block_start":
            block = event.get("content_block") or {}
            if block.get("type") == "tool_use":
                self.activity = TOOL_WORDS.get(block.get("name"), "Reading the code")
        elif etype == "content_block_delta":
            delta = event.get("delta") or {}
            if delta.get("type") == "text_delta":
                self.text += delta.get("text", "")
                self.activity = None
