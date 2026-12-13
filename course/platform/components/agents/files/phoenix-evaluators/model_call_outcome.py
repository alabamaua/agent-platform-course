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
    return cur


def evaluate(output=None, input=None, metadata=None):
    meta = metadata or dict()
    attrs = meta.get("attributes") or dict()
    status = _attr(attrs, ["http", "response", "status_code"])
    try:
        status = int(status)
    except Exception:
        status = None
    if (status is not None and status >= 400) or str(meta.get("status_code") or "").upper() == "ERROR":
        return "failed"
    reason = _attr(attrs, ["llm", "finish_reason"])
    if reason is None:
        reasons = _attr(attrs, ["gen_ai", "response", "finish_reasons"])
        if isinstance(reasons, list) and reasons:
            reason = reasons[0]
        else:
            reason = reasons
    if str(reason or "").lower() in ("length", "max_tokens"):
        return "truncated"
    return "ok"
