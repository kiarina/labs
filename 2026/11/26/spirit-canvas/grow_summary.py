"""Summarizes grow_check.sh's turns (Part 21): time, tools, tokens, and how
the page was changed (canvas_file edits, whole pages sent, files written)."""
import json
import sys

form = sys.argv[1]
rows = []
prev = {"outputTokens": 0, "inputTokens": 0, "cachedInputTokens": 0, "reasoningOutputTokens": 0}
for n in range(1, 6):
    d = json.load(open(f"work/logs/grow-{form}-{n}.json"))
    t = d["timing"]
    tools = t["tools"]
    tool_entries = [e for e in d["entries"] if e["role"] == "tool"]
    whole = sum(1 for e in tool_entries if e["tool"] in ("canvas_put", "canvas_update") and '"html"' in e["text"])
    edits = sum(1 for e in tool_entries if e["tool"] == "canvas_file" and '"edit"' in e["text"])
    finds = sum(1 for e in tool_entries if e["tool"] == "canvas_file" and '"find"' in e["text"])
    reads = sum(1 for e in tool_entries if e["tool"] == "canvas_file" and '"read"' in e["text"])
    batch = sum(1 for e in tool_entries if e["tool"] == "canvas_file" and '"edits"' in e["text"])
    writes = sum(1 for e in tool_entries if e["tool"] == "canvas_file" and '"write"' in e["text"])
    # The usage is the conversation's running total: a turn is the difference.
    tot = t["usage"]["total"]
    u = {k: tot[k] - prev[k] for k in prev}
    prev = tot
    sent = sum(len(e["text"]) for e in tool_entries)
    rows.append({"turn": n, "s": d["waited_s"], "tools": len(tools), "output": u["outputTokens"],
                 "reasoning": u["reasoningOutputTokens"], "input": u["inputTokens"], "cached": u["cachedInputTokens"],
                 "tool_log_chars": sent,
                 "page_sent_whole": whole, "file_edits": edits, "file_finds": finds, "file_reads": reads, "batch_edits": batch, "file_writes": writes,
                 "spirit": next((e["text"] for e in reversed(d["entries"]) if e["role"] == "spirit"), "")[:160]})
print(json.dumps(rows, ensure_ascii=False, indent=1))
