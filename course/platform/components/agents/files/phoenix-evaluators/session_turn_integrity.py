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
    sid = _attr(attrs, ["session", "id"])
    has_session = isinstance(sid, str) and sid.strip() != ""
    has_user = False
    msgs = _attr(attrs, ["gen_ai", "input", "messages"])
    if isinstance(msgs, list):
        for m in msgs:
            if isinstance(m, dict) and str(m.get("role") or "").lower() == "user":
                has_user = True
                break
    if not has_user and isinstance(attrs, dict):
        for k, v in attrs.items():
            if (isinstance(k, str) and k.startswith("llm.input_messages.")
                    and k.endswith(".message.role") and str(v).lower() == "user"):
                has_user = True
                break
    return "true" if has_session and has_user else "false"
