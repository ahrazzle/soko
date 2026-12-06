"""Fail-closed stdio framing and strict JSON parsing regression tests for soko_mcp.server."""
from __future__ import annotations

import io
import json
import unittest

from soko_mcp.server import _MAX_JSON_BYTES, _MAX_JSON_DEPTH, _read_next_message, _write_message


class TestMcpTransportHardening(unittest.TestCase):
    def test_valid_ndjson_and_content_length(self) -> None:
        msg = {"jsonrpc": "2.0", "id": 1, "method": "ping"}
        buf = io.BytesIO()
        _write_message(buf, msg, use_content_length=False)
        buf.seek(0)
        parsed, use_cl = _read_next_message(buf)
        self.assertEqual(parsed, msg)
        self.assertFalse(use_cl)

        buf2 = io.BytesIO()
        _write_message(buf2, msg, use_content_length=True)
        buf2.seek(0)
        parsed2, use_cl2 = _read_next_message(buf2)
        self.assertEqual(parsed2, msg)
        self.assertTrue(use_cl2)

    def test_rejects_duplicate_json_keys(self) -> None:
        buf = io.BytesIO(b'{"jsonrpc":"2.0","id":1,"id":2,"method":"ping"}\n')
        with self.assertRaisesRegex(ValueError, "Duplicate JSON object key"):
            _read_next_message(buf)

    def test_rejects_nonfinite_constants(self) -> None:
        for tok in (b"NaN", b"Infinity", b"-Infinity"):
            buf = io.BytesIO(b'{"jsonrpc":"2.0","id":1,"x":' + tok + b"}\n")
            with self.assertRaisesRegex(ValueError, "Non-finite JSON constant"):
                _read_next_message(buf)

    def test_rejects_excessive_nesting_depth(self) -> None:
        deep = b"[" * (_MAX_JSON_DEPTH + 2) + b"1" + b"]" * (_MAX_JSON_DEPTH + 2) + b"\n"
        with self.assertRaisesRegex(ValueError, "JSON nesting depth"):
            _read_next_message(io.BytesIO(deep))

    def test_rejects_invalid_and_truncated_content_length(self) -> None:
        for bad_len in (-1, 0, _MAX_JSON_BYTES + 1):
            raw = f"Content-Length: {bad_len}\r\n\r\n{{}}".encode("ascii")
            with self.assertRaisesRegex(ValueError, "out of bounds"):
                _read_next_message(io.BytesIO(raw))

        trunc = b"Content-Length: 50\r\n\r\n{\"id\":1}"
        with self.assertRaisesRegex(ValueError, "Truncated Content-Length"):
            _read_next_message(io.BytesIO(trunc))

    def test_write_message_rejects_nan(self) -> None:
        with self.assertRaises(ValueError):
            _write_message(io.BytesIO(), {"x": float("nan")}, use_content_length=False)


if __name__ == "__main__":
    unittest.main()
