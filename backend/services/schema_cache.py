import threading
from typing import Optional
from sqlalchemy import inspect

_LOCK = threading.Lock()
_TABLE_EXISTS_CACHE: dict[tuple[str, str], bool] = {}
_COLUMNS_CACHE: dict[tuple[str, str], set[str]] = {}
_ONCE_GUARD_DONE: set[tuple[str, str]] = set()


def _bind_key(bind) -> str:
    if bind is None:
        return "none"
    url = getattr(bind, "url", None)
    if url is not None:
        return f"{id(bind)}:{url}"
    return str(id(bind))


def has_table_cached(bind_or_db, table_name: str) -> bool:
    """Checks table existence once per engine/bind and caches the result."""
    bind = getattr(bind_or_db, "get_bind", lambda: bind_or_db)()
    if bind is None:
        return False
    key = (_bind_key(bind), table_name)
    with _LOCK:
        cached = _TABLE_EXISTS_CACHE.get(key)
    if cached is not None:
        return cached
    exists = bool(inspect(bind).has_table(table_name))
    with _LOCK:
        _TABLE_EXISTS_CACHE[key] = exists
    return exists


def get_columns_cached(bind_or_db, table_name: str) -> set[str]:
    """Returns table column names once per engine/bind and caches the result."""
    bind = getattr(bind_or_db, "get_bind", lambda: bind_or_db)()
    if bind is None:
        return set()
    key = (_bind_key(bind), table_name)
    with _LOCK:
        cached = _COLUMNS_CACHE.get(key)
    if cached is not None:
        return set(cached)
    cols = {c["name"] for c in inspect(bind).get_columns(table_name)}
    with _LOCK:
        _COLUMNS_CACHE[key] = set(cols)
    return cols


def mark_guard_done(bind_or_db, guard_name: str) -> None:
    bind = getattr(bind_or_db, "get_bind", lambda: bind_or_db)()
    with _LOCK:
        _ONCE_GUARD_DONE.add((_bind_key(bind), guard_name))


def is_guard_done(bind_or_db, guard_name: str) -> bool:
    bind = getattr(bind_or_db, "get_bind", lambda: bind_or_db)()
    with _LOCK:
        return (_bind_key(bind), guard_name) in _ONCE_GUARD_DONE


def invalidate_schema_cache(bind_or_db=None, table_name: Optional[str] = None) -> None:
    """Clears cached schema metadata (after migrations or in tests)."""
    with _LOCK:
        if bind_or_db is None and table_name is None:
            _TABLE_EXISTS_CACHE.clear()
            _COLUMNS_CACHE.clear()
            _ONCE_GUARD_DONE.clear()
            return
        bkey = _bind_key(getattr(bind_or_db, "get_bind", lambda: bind_or_db)()) if bind_or_db is not None else None
        for d in (_TABLE_EXISTS_CACHE, _COLUMNS_CACHE, _ONCE_GUARD_DONE):
            if isinstance(d, set):
                rm = [k for k in d if (bkey is None or k[0] == bkey)]
                for k in rm:
                    d.discard(k)
            else:
                rm = [
                    k for k in d
                    if (bkey is None or k[0] == bkey) and (table_name is None or k[1] == table_name)
                ]
                for k in rm:
                    d.pop(k, None)
