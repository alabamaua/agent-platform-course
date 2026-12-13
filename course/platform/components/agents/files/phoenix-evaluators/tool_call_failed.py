import json


def _load(v):
    if isinstance(v, str):
        s = v.strip()
        if s[:1] in ("[", "{"):
            try:
                return json.loads(s)
            except Exception:
                return v
    return v


def _attr(attrs, path):
    cur = attrs
    for k in path:
        if isinstance(cur, dict) and k in cur:
            cur = cur[k]
        else:
            cur = None
            break
    if cur is None and isinstance(attrs, dict):
        cur = attrs.get(".".join(path))
    return _load(cur)


def evaluate(output=None, input=None, metadata=None):
    attrs = (metadata or dict()).get("attributes") or dict()
    resp = _attr(attrs, ["gcp", "vertex", "agent", "tool_response"])
    if resp is None:
        return "false"
    if isinstance(resp, str):
        raw = resp
    else:
        try:
            raw = json.dumps(resp, default=str)
        except Exception:
            raw = str(resp)
    compact = "".join(raw.split())
    return "true" if '"error"' in compact else "false"
