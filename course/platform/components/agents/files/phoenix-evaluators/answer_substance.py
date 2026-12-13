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
    texts = []
    msgs = _attr(attrs, ["gen_ai", "output", "messages"])
    if isinstance(msgs, list):
        for m in msgs:
            if not isinstance(m, dict):
                continue
            if m.get("finish_reason") not in (None, "", "stop"):
                continue
            for p in (m.get("parts") or []):
                if isinstance(p, dict) and isinstance(p.get("content"), str):
                    texts.append(p["content"])
            c = m.get("content")
            if isinstance(c, str):
                texts.append(c)
    if not texts and isinstance(attrs, dict):
        for k, v in attrs.items():
            if (isinstance(k, str) and k.startswith("llm.output_messages.")
                    and k.endswith(".message.content") and isinstance(v, str)):
                texts.append(v)
    text = " ".join(texts).strip()
    return "true" if len(text) >= 40 else "false"
