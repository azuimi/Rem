"""Loaded automatically by every Python process Rem starts for PDF translation (PYTHONPATH),
including BabelDOC's worker subprocess. If REM_DEEPSEEK_IP is set, api.deepseek.com resolves to that
address first — Rem's own client already found which of DeepSeek's addresses works on this network.
TLS still verifies the certificate for api.deepseek.com (only the address order changes)."""
import os
import socket

_PIN = os.environ.get("REM_DEEPSEEK_IP")
if _PIN:
    _orig = socket.getaddrinfo

    def _getaddrinfo(host, *args, **kwargs):
        res = _orig(host, *args, **kwargs)
        if host == "api.deepseek.com":
            try:
                pinned = _orig(_PIN, *args, **kwargs)
            except OSError:
                return res
            return pinned + [r for r in res if r[4][0] != _PIN]
        return res

    socket.getaddrinfo = _getaddrinfo
