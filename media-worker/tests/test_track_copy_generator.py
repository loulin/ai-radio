from __future__ import annotations

import asyncio
import json
import random
import time
import unittest
from typing import Any

import httpx

from app.text_model.generator import (
    CREATIVE_ANCHORS,
    DEFAULT_FALLBACK_TITLE,
    TITLE_HARD_WIDTH_DEFAULT,
    TITLE_PATTERNS,
    TrackCopyGenerator,
    _validate_and_format_lyrics,
    clean_title,
    derive_title_seed,
    extract_hot_chars,
    fallback_title,
    is_duplicate_title,
    is_valid_title,
    visual_width,
)


class _StubTransport(httpx.AsyncBaseTransport):
    def __init__(self, handler):
        self._handler = handler
        self.calls: list[dict[str, Any]] = []

    async def handle_async_request(self, request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content.decode("utf-8")) if request.content else None
        self.calls.append({"method": request.method, "url": str(request.url), "body": body})
        result = self._handler(request, body, len(self.calls))
        if hasattr(result, "__await__"):
            result = await result
        return result


class _SlowTrickleStream(httpx.AsyncByteStream):
    def __init__(self, payload: bytes, *, chunks: int = 20, delay: float = 0.05) -> None:
        self._payload = payload
        self._chunks = chunks
        self._delay = delay

    async def __aiter__(self):
        chunk_size = max(1, len(self._payload) // self._chunks)
        for start in range(0, len(self._payload), chunk_size):
            await asyncio.sleep(self._delay)
            yield self._payload[start : start + chunk_size]

    async def aclose(self) -> None:
        return None


class _FakeClock:
    def __init__(self) -> None:
        self.now = 0.0

    def __call__(self) -> float:
        return self.now

    def advance(self, seconds: float) -> None:
        self.now += seconds


def _chat_json(payload: Any, *, status_code: int = 200) -> httpx.Response:
    content = payload if isinstance(payload, str) else json.dumps(payload, ensure_ascii=False)
    return httpx.Response(
        status_code,
        json={"choices": [{"message": {"content": content}}]},
    )


def _ok_titles(*titles: str) -> httpx.Response:
    return _chat_json({"titles": list(titles)})


def _valid_zh_lyrics() -> dict[str, list[str]]:
    return {
        "verse1": ["细雨敲着玻璃窗", "桌角台灯还没关", "旧磁带转了一圈"],
        "chorus": ["别急着收起雨伞", "街口还有亮着的灯", "今晚慢一点回家"],
        "verse2": ["风把帘子吹起来", "杯口还剩半口温热", "远方地铁刚刚过站"],
    }


class TrackCopyGeneratorTest(unittest.IsolatedAsyncioTestCase):
    def test_visual_width_and_validation(self) -> None:
        self.assertEqual(visual_width("雨夜末班车"), 10)
        self.assertEqual(visual_width("Afterglow"), 9)
        self.assertTrue(is_valid_title("Window Seat at Dawn", hard_width=40))
        # Titles are English-only regardless of lyric/prompt language.
        self.assertFalse(is_valid_title("窗边最后一杯拿铁", hard_width=40))
        self.assertFalse(is_valid_title("这是一段超过十个汉字的超级长曲目标题", hard_width=40))
        self.assertFalse(is_valid_title("AI生成的歌", hard_width=40))
        self.assertFalse(is_valid_title("Morning 阳光", hard_width=40))
        self.assertFalse(is_valid_title("Café Window", hard_width=40))
        self.assertFalse(is_valid_title("A" * 41, hard_width=40))
        self.assertTrue(is_valid_title("Old Cassette '99", hard_width=40))

    def test_fallback_title_strips_suffix_and_truncates(self) -> None:
        self.assertEqual(
            fallback_title("Rainy night city folk, warm lamp by the window (Faint Light Version #22:45)", hard_width=40),
            "Rainy night city folk",
        )
        # Non-English prompts still fall back to a clean ASCII English title.
        chinese_fallback = fallback_title(
            "雨夜城市民谣，窗外细雨与暖黄台灯（微光版 #22:45）", hard_width=40
        )
        self.assertEqual(chinese_fallback, DEFAULT_FALLBACK_TITLE)
        self.assertTrue(chinese_fallback.isascii())
        self.assertTrue(is_valid_title(chinese_fallback))
        self.assertEqual(fallback_title("   ", hard_width=40), DEFAULT_FALLBACK_TITLE)

    def test_hot_chars_and_dedup(self) -> None:
        recent = ["雨夜末班车", "雨后霓虹灯", "深夜便利店"]
        hot = extract_hot_chars(recent)
        self.assertIn("雨", hot)
        self.assertIn("夜", hot)
        self.assertTrue(is_duplicate_title("雨夜末班车", recent))
        self.assertTrue(is_duplicate_title("雨夜的末班车", recent))
        self.assertFalse(is_duplicate_title("旧书页折角", recent))

    async def test_disabled_uses_fallback_and_preserves_user_lyrics(self) -> None:
        gen = TrackCopyGenerator(enabled=False, base_url="http://127.0.0.1:8000/v1")
        result = await gen.generate(
            {
                "id": "req-1",
                "source_type": "text",
                "prompt": "午后阳光 City Pop，律动贝斯",
                "lyrics": "风吹过窗台",
                "language": "zh",
            }
        )
        self.assertEqual(result.title, DEFAULT_FALLBACK_TITLE)
        self.assertTrue(result.title.isascii())
        self.assertEqual(result.title_source, "fallback")
        self.assertEqual(result.lyrics, "风吹过窗台")
        self.assertEqual(result.lyrics_source, "user")

    async def test_autofill_never_generates_lyrics_and_prefers_non_first_title(self) -> None:
        def handler(_req: httpx.Request, body: dict[str, Any] | None, _idx: int) -> httpx.Response:
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "message": {
                                "content": json.dumps(
                                    {"titles": ["First Formula Title", "Folded Ticket Stub", "Hallway Motion Light"]},
                                    ensure_ascii=False,
                                )
                            }
                        }
                    ]
                },
            )

        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="test-model",
                lyrics_mode="requested_only",
                http_client=client,
            )
            result = await gen.generate(
                {
                    "id": "req-auto-1",
                    "source_type": "autofill",
                    "prompt": "雨夜城市民谣，窗外细雨与暖黄台灯",
                    "language": "zh",
                    "target_duration_sec": 120,
                    "recent_titles": ["雨夜末班车"],
                }
            )
        self.assertEqual(result.title_source, "llm")
        self.assertIn(result.title, {"Folded Ticket Stub", "Hallway Motion Light"})
        self.assertIsNone(result.lyrics)
        self.assertEqual(result.lyrics_source, "none")
        # Verify disable_thinking flags were sent
        sent_body = transport.calls[0]["body"]
        self.assertEqual(sent_body["chat_template_kwargs"], {"enable_thinking": False})
        self.assertEqual(sent_body["reasoning_effort"], "none")

    async def test_requested_song_can_generate_optional_lyrics(self) -> None:
        def handler(_req: httpx.Request, _body: dict[str, Any] | None, _idx: int) -> httpx.Response:
            return httpx.Response(
                200,
                json={
                    "choices": [
                        {
                            "message": {
                                "content": json.dumps(
                                    {
                                        "titles": ["Old Cassette", "Streetlight Puddle", "Warm Cup by the Window"],
                                        "verse1": ["细雨敲着玻璃窗", "桌角台灯还没关", "旧磁带转了一圈"],
                                        "chorus": ["别急着收起雨伞", "街口还有亮着的灯", "今晚慢一点回家"],
                                        "verse2": ["风把帘子吹起来", "杯口还剩半口温热", "远方地铁刚刚过站"],
                                    },
                                    ensure_ascii=False,
                                )
                            }
                        }
                    ]
                },
            )

        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="test-model",
                lyrics_mode="requested_random",
                lyrics_probability=1.0,
                http_client=client,
            )
            result = await gen.generate(
                {
                    "id": "req-user-1",
                    "source_type": "text",
                    "prompt": "雨夜城市民谣，轻柔女声",
                    "language": "zh",
                    "target_duration_sec": 60,
                    "recent_titles": [],
                }
            )
        self.assertEqual(result.title_source, "llm")
        self.assertEqual(result.lyrics_source, "llm")
        self.assertIsNotNone(result.lyrics)
        # Chorus is repeated twice by code (4 sections total)
        assert result.lyrics is not None
        self.assertEqual(len(result.lyrics.split("\n\n")), 4)

    async def test_requested_title_is_authoritative_without_model_rewriting(self) -> None:
        transport = _StubTransport(lambda *_args: _chat_json({"titles": ["should not be used"]}))
        async with httpx.AsyncClient(transport=transport) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="test-model",
                lyrics_mode="off",
                http_client=client,
            )
            result = await gen.generate(
                {
                    "id": "req-title-1",
                    "source_type": "voice",
                    "prompt": "雨夜城市民谣，轻柔女声",
                    "language": "zh",
                    "target_duration_sec": 60,
                    "recent_titles": [],
                    "requested_title": "  《末班车》  ",
                }
            )
        self.assertEqual(result.title, "《末班车》")
        self.assertEqual(result.title_source, "user")
        self.assertEqual(result.lyrics_source, "none")
        self.assertEqual(transport.calls, [])

    async def test_lyrics_mode_generate_overrides_disabled_default_and_keeps_requested_title(self) -> None:
        payload = {"titles": ["一个有效候选标题", "另一个有效候选标题"], **_valid_zh_lyrics()}

        def handler(_req: httpx.Request, _body: dict[str, Any] | None, _idx: int) -> httpx.Response:
            return _chat_json(payload)

        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="test-model",
                lyrics_mode="off",
                http_client=client,
            )
            result = await gen.generate(
                {
                    "id": "req-lyrics-mode-1",
                    "source_type": "voice",
                    "prompt": "雨夜城市民谣，轻柔女声",
                    "language": "zh",
                    "target_duration_sec": 60,
                    "recent_titles": [],
                    "requested_title": "我自己起的名字",
                    "lyrics_mode": "generate",
                }
            )
        self.assertEqual(result.title, "我自己起的名字")
        self.assertEqual(result.title_source, "user")
        self.assertEqual(result.lyrics_source, "llm")
        self.assertIsNotNone(result.lyrics)
        self.assertTrue(len(transport.calls) >= 1)
    async def test_network_error_falls_back_gracefully(self) -> None:
        def handler(_req: httpx.Request, _body: dict[str, Any] | None, _idx: int) -> httpx.Response:
            raise httpx.ConnectTimeout("timeout")

        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="test-model",
                http_client=client,
            )
            result = await gen.generate(
                {
                    "id": "req-err-1",
                    "source_type": "autofill",
                    "prompt": "深夜自习 Lo-Fi，温暖电钢琴",
                    "language": "instrumental",
                }
            )
        self.assertEqual(result.title, DEFAULT_FALLBACK_TITLE)
        self.assertTrue(result.title.isascii())
        self.assertEqual(result.title_source, "fallback")
        self.assertIsNone(result.lyrics)

    async def _generate_with_handler(
        self,
        handler: Any,
        task: dict[str, Any],
        **gen_kwargs: Any,
    ) -> tuple[Any, _StubTransport]:
        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport) as client:
            kwargs: dict[str, Any] = {
                "enabled": True,
                "base_url": "http://127.0.0.1:8000/v1",
                "model_name": "test-model",
                "http_client": client,
            }
            kwargs.update(gen_kwargs)
            generator = TrackCopyGenerator(**kwargs)
            result = await generator.generate(task)
        return result, transport

    def test_english_word_boundary_validation_and_false_positives(self) -> None:
        for title in (
            "Rain",
            "Peaceful",
            "Wait",
            "Rain on the Window",
            "Peaceful Evening",
            "Wait for Dawn",
        ):
            with self.subTest(title=title):
                self.assertTrue(is_valid_title(title))
        for title in ("AI Song", "ACE Mix", "LLM Tune", "GPT-4", "Qwen2"):
            with self.subTest(title=title):
                self.assertFalse(is_valid_title(title))

    def test_clean_title_internal_punctuation_numbers_timestamp_and_newline(self) -> None:
        self.assertEqual(clean_title("雨夜，灯火 2024 #22:45"), "雨夜灯火")
        self.assertEqual(clean_title("01. 晚风·站台"), "晚风站台")
        self.assertEqual(clean_title("Lo-Fi Night"), "Lo-Fi Night")
        self.assertEqual(clean_title("雨夜\n灯火"), "")
        self.assertFalse(is_valid_title("雨夜\n灯火"))
        self.assertFalse(is_valid_title("雨夜\r灯火"))
        self.assertEqual(clean_title({"title": "雨夜"}), "")

    def test_type_strictness_for_titles_and_lyrics(self) -> None:
        for bad_title in ({"title": "雨夜灯火"}, ["雨夜灯火"], 123, None):
            with self.subTest(bad_title=bad_title):
                self.assertFalse(is_valid_title(bad_title))  # type: ignore[arg-type]

        gen = TrackCopyGenerator(enabled=False, base_url="http://127.0.0.1:8000/v1")
        selected = gen._select_title(
            [{"title": "雨夜灯火"}, ["雨夜灯火"], 123, None, "雨夜,灯火", "Night Lights"],
            [],
            random.Random(0),
        )
        self.assertEqual(selected, "Night Lights")

        for bad_item in ({"line": "细雨敲着玻璃窗"}, ["细雨敲着玻璃窗"], 123, None):
            with self.subTest(bad_item=bad_item):
                lyrics = _valid_zh_lyrics()
                lyrics["verse1"][0] = bad_item  # type: ignore[list-item]
                self.assertIsNone(
                    _validate_and_format_lyrics(
                        lyrics, lines_per_section=3, language="zh"
                    )
                )

    def test_fallback_title_dedup_and_deterministic_alternatives(self) -> None:
        prompt = "Rainy city folk, warm window lights"
        recent = ["Rainy city folk"]
        title = fallback_title(prompt, recent_titles=recent)
        self.assertEqual(title, "warm window lights")
        self.assertTrue(is_valid_title(title))
        self.assertFalse(is_duplicate_title(title, recent))

        occupied = [*CREATIVE_ANCHORS, "Rainy city folk", "warm window lights"]
        alt = fallback_title(prompt, recent_titles=occupied)
        self.assertTrue(is_valid_title(alt))
        self.assertFalse(is_duplicate_title(alt, occupied))
        self.assertEqual(alt, fallback_title(prompt, recent_titles=occupied))

        default_alt = fallback_title("   ", recent_titles=[DEFAULT_FALLBACK_TITLE])
        self.assertNotEqual(default_alt, DEFAULT_FALLBACK_TITLE)
        self.assertTrue(is_valid_title(default_alt))

    def test_english_fallback_never_truncates_mid_word(self) -> None:
        title = fallback_title("Peaceful evening drive with warm piano", hard_width=20)
        self.assertEqual(title, "Peaceful evening")
        self.assertTrue(is_valid_title(title))
        source_words = {"Peaceful", "evening", "drive", "with", "warm", "piano"}
        for word in title.split():
            self.assertIn(word, source_words)
        self.assertNotIn("dri", title)

        title2 = fallback_title("Rain on the window at night", hard_width=20)
        self.assertEqual(title2, "Rain on the window")
        self.assertTrue(is_valid_title(title2))

        long_word = fallback_title(
            "Supercalifragilisticexpialidocious", hard_width=20, language="en"
        )
        self.assertTrue(is_valid_title(long_word))
        self.assertNotIn("Supercali", long_word)

    async def test_disabled_fallback_uses_recent_title_dedup(self) -> None:
        gen = TrackCopyGenerator(enabled=False, base_url="http://127.0.0.1:8000/v1")
        result = await gen.generate(
            {
                "id": "req-disabled-dedup",
                "source_type": "text",
                "prompt": "Rainy night bus ride, warm window light",
                "language": "zh",
                "recent_titles": ["Rainy night bus ride"],
            }
        )
        self.assertEqual(result.title, "warm window light")
        self.assertEqual(result.title_source, "fallback")
        self.assertEqual(result.lyrics_source, "none")

    async def test_ja_title_rule_and_lyrics_length_rules(self) -> None:
        async def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            return _ok_titles("Night Train Home", "Window Glow", "Distant Whistle")

        result, transport = await self._generate_with_handler(
            handler,
            {
                "id": "req-ja-title",
                "source_type": "text",
                "prompt": "夜の街を歩く",
                "language": "ja",
                "target_duration_sec": 60,
                "recent_titles": [],
            },
            lyrics_mode="off",
        )
        self.assertEqual(result.title_source, "llm")
        self.assertIn(result.title, {"Window Glow", "Distant Whistle"})
        self.assertTrue(result.title.isascii())
        system_prompt = transport.calls[0]["body"]["messages"][0]["content"]
        self.assertIn("ASCII English", system_prompt)
        # Even Japanese/Chinese requests keep ASCII English titles.
        self.assertFalse(is_valid_title("夜の電車", language="ja"))
        self.assertTrue(is_valid_title("Night Train", language="ja"))

        ja_lyrics: dict[str, Any] = {
            "verse1": ["夢の続き", "夜の電車に揺られて", "窓の外には星がある"],
            "chorus": ["冷たい風が頬を切る", "遠い汽笛が聞こえてる", "今はまだ帰りたくない"],
            "verse2": ["街の灯りがにじんでく", "足元だけ見つめてく", "明日のことは分からない"],
        }
        formatted = _validate_and_format_lyrics(
            ja_lyrics, lines_per_section=3, language="ja"
        )
        self.assertIsNotNone(formatted)
        assert formatted is not None
        self.assertEqual(len(formatted.split("\n\n")), 4)
        # 4 个字符的日文行应被接受（英文规则的最小长度是 6）。
        self.assertIn("夢の続き", formatted)

        too_short = dict(ja_lyrics)
        too_short["verse1"] = ["夢の音", *ja_lyrics["verse1"][1:]]
        self.assertIsNone(
            _validate_and_format_lyrics(too_short, lines_per_section=3, language="ja")
        )

        wrong_script = dict(ja_lyrics)
        wrong_script["verse1"] = ["雨夜城市民谣歌", *ja_lyrics["verse1"][1:]]
        self.assertIsNone(
            _validate_and_format_lyrics(wrong_script, lines_per_section=3, language="ja")
        )

    async def test_non_english_prompt_and_llm_titles_still_yield_ascii_english_title(
        self,
    ) -> None:
        async def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            # Model ignores the rule and returns CJK titles for both attempts.
            return _ok_titles("夜の電車", "窗边的灯", "远方的汽笛")

        result, transport = await self._generate_with_handler(
            handler,
            {
                "id": "req-non-english-title",
                "source_type": "text",
                "prompt": "雨夜城市民谣，窗外细雨与暖黄台灯",
                "language": "zh",
                "target_duration_sec": 60,
                "recent_titles": [],
            },
            lyrics_mode="off",
        )
        self.assertEqual(result.title_source, "fallback")
        self.assertEqual(result.title, DEFAULT_FALLBACK_TITLE)
        self.assertTrue(result.title.isascii())
        self.assertTrue(is_valid_title(result.title))
        self.assertNotRegex(result.title, r"[^\x00-\x7F]")
        # Title failure triggers one retry, then degrades cleanly to fallback.
        self.assertEqual(len(transport.calls), 2)
        first_payload = json.loads(transport.calls[0]["body"]["messages"][1]["content"])
        self.assertEqual(first_payload["language"], "zh")

    async def test_autofill_defaults_to_en_and_never_requests_lyrics(self) -> None:
        async def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            return _ok_titles("First Candidate", "Porch Light Morning", "Quiet Corner")

        result, transport = await self._generate_with_handler(
            handler,
            {
                "id": "req-autofill-default-en",
                "source_type": "autofill",
                "prompt": "清晨微风原声吉他民谣，明亮通透的晨间咖啡馆氛围",
                "target_duration_sec": 120,
                "recent_titles": [],
            },
            lyrics_mode="requested_random",
            lyrics_probability=1.0,
        )
        self.assertEqual(result.title_source, "llm")
        self.assertIn(result.title, {"Porch Light Morning", "Quiet Corner"})
        self.assertTrue(result.title.isascii())
        self.assertIsNone(result.lyrics)
        self.assertEqual(result.lyrics_source, "none")
        sent = json.loads(transport.calls[0]["body"]["messages"][1]["content"])
        self.assertEqual(sent["language"], "en")
        system_prompt = transport.calls[0]["body"]["messages"][0]["content"]
        self.assertIn("ASCII English", system_prompt)

    def test_default_title_width_avoids_mid_word_truncation(self) -> None:
        gen = TrackCopyGenerator(enabled=False, base_url="http://127.0.0.1:8000/v1")
        self.assertEqual(gen._title_hard_width, 40)
        self.assertEqual(TITLE_HARD_WIDTH_DEFAULT, 40)
        source = "Morning sunlight acoustic indie folk gentle breeze and soft piano"
        title = fallback_title(source, hard_width=TITLE_HARD_WIDTH_DEFAULT)
        self.assertEqual(title, "Morning sunlight acoustic indie folk")
        self.assertTrue(is_valid_title(title))
        for word in title.split():
            self.assertIn(word, source.split())
        self.assertLessEqual(visual_width(title), 40)

    def test_lyrics_reject_newlines_markdown_sections_and_language_mismatch(self) -> None:
        base = _valid_zh_lyrics()
        for bad_line in (
            "细雨敲着玻璃窗\n第二行",
            "[Verse 1]",
            "**雨夜灯火**",
            "副歌：慢慢走",
            "\x60\x60\x60",
        ):
            with self.subTest(bad_line=bad_line):
                parsed = {key: list(lines) for key, lines in base.items()}
                parsed["verse1"][0] = bad_line
                self.assertIsNone(
                    _validate_and_format_lyrics(
                        parsed, lines_per_section=3, language="zh"
                    )
                )

        parsed = {key: list(lines) for key, lines in base.items()}
        parsed["chorus"] = "整段字符串不是数组"  # type: ignore[assignment]
        self.assertIsNone(
            _validate_and_format_lyrics(parsed, lines_per_section=3, language="zh")
        )

        parsed = {key: list(lines) for key, lines in base.items()}
        parsed["verse1"] = parsed["verse1"][:2]
        self.assertIsNone(
            _validate_and_format_lyrics(parsed, lines_per_section=3, language="zh")
        )

        parsed = {key: list(lines) for key, lines in base.items()}
        parsed["verse1"] = tuple(parsed["verse1"])  # type: ignore[assignment]
        self.assertIsNone(
            _validate_and_format_lyrics(parsed, lines_per_section=3, language="zh")
        )

        wrong_language = {key: list(lines) for key, lines in base.items()}
        wrong_language["verse1"][0] = "city lights shine"
        self.assertIsNone(
            _validate_and_format_lyrics(
                wrong_language, lines_per_section=3, language="zh"
            )
        )

        en_lyrics = {
            "verse1": ["softly falls the evening rain", "warm light by the window", "old tape turns around again"],
            "chorus": ["do not hurry to go home", "streetlights still glow ahead", "slow down and breathe tonight"],
            "verse2": ["wind lifts the curtain high", "half a cup still warm", "the last train passes by"],
        }
        self.assertIsNotNone(
            _validate_and_format_lyrics(en_lyrics, lines_per_section=3, language="en")
        )
        en_wrong = {key: list(lines) for key, lines in en_lyrics.items()}
        en_wrong["verse2"][0] = "雨夜灯火照窗台"
        self.assertIsNone(
            _validate_and_format_lyrics(en_wrong, lines_per_section=3, language="en")
        )

    async def test_retry_payload_retains_generation_context_and_derived_seed(self) -> None:
        async def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, idx: int
        ) -> httpx.Response:
            if idx == 1:
                return _ok_titles("AI生成", "GPT-4", "Qwen2")
            return _ok_titles("Old Cassette", "Hallway Motion Light")

        task = {
            "id": "req-retry-context",
            "source_type": "text",
            "prompt": "雨夜城市民谣，窗外细雨与暖黄台灯",
            "vocal_style": "female",
            "language": "zh",
            "target_duration_sec": 60,
            "recent_titles": ["最近的歌"],
        }
        result, transport = await self._generate_with_handler(
            handler, task, lyrics_mode="off", timeout_s=2.0
        )
        self.assertEqual(result.title_source, "llm")
        self.assertIn(result.title, {"Old Cassette", "Hallway Motion Light"})
        self.assertEqual(len(transport.calls), 2)
        first_request = transport.calls[0]["body"]
        retry_request = transport.calls[1]["body"]
        first = json.loads(first_request["messages"][1]["content"])
        retry = json.loads(retry_request["messages"][1]["content"])
        for key in (
            "music_prompt",
            "vocal_style",
            "language",
            "creative_anchor_optional",
            "title_pattern",
            "recent_titles_do_not_repeat",
            "avoid_overused_chars",
        ):
            with self.subTest(key=key):
                self.assertEqual(retry[key], first[key])
        self.assertEqual(first["vocal_style"], "female")
        self.assertEqual(first["language"], "zh")
        self.assertNotEqual(first["instruction"], retry["instruction"])
        self.assertEqual(first_request["seed"], derive_title_seed("req-retry-context", 0))
        self.assertEqual(retry_request["seed"], derive_title_seed("req-retry-context", 1))

    async def test_title_seed_is_derived_from_request_id_not_clock(self) -> None:
        async def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            return _ok_titles("Old Cassette", "Hallway Motion Light")

        task = {
            "id": "req-seed-stable",
            "source_type": "text",
            "prompt": "雨夜城市民谣",
            "language": "zh",
            "target_duration_sec": 60,
            "recent_titles": [],
        }
        _, first_transport = await self._generate_with_handler(handler, task)
        _, second_transport = await self._generate_with_handler(handler, task)
        self.assertEqual(len(first_transport.calls), 1)
        self.assertEqual(len(second_transport.calls), 1)
        self.assertEqual(
            first_transport.calls[0]["body"]["seed"],
            second_transport.calls[0]["body"]["seed"],
        )
        self.assertEqual(
            first_transport.calls[0]["body"]["seed"],
            derive_title_seed("req-seed-stable", 0),
        )
        self.assertNotEqual(
            derive_title_seed("req-seed-stable", 0),
            derive_title_seed("req-seed-stable", 1),
        )

    async def test_slow_trickle_response_is_cut_by_total_budget(self) -> None:
        raw_payload = json.dumps(
            {
                "choices": [
                    {
                        "message": {
                            "content": json.dumps(
                                {"titles": ["旧磁带"]}, ensure_ascii=False
                            )
                        }
                    }
                ]
            },
            ensure_ascii=False,
        ).encode("utf-8")

        def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            return httpx.Response(
                200,
                headers={"content-type": "application/json"},
                stream=_SlowTrickleStream(raw_payload, chunks=20, delay=0.05),
            )

        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport, timeout=5.0) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="test-model",
                timeout_s=5.0,
                total_budget_s=0.2,
                http_client=client,
            )
            started = time.monotonic()
            result = await gen.generate(
                {
                    "id": "req-slow-trickle",
                    "source_type": "autofill",
                    "prompt": "雨夜城市民谣，窗外细雨与暖黄台灯",
                    "language": "zh",
                    "target_duration_sec": 60,
                    "recent_titles": [],
                }
            )
            elapsed = time.monotonic() - started
        self.assertEqual(result.title_source, "fallback")
        self.assertEqual(result.title, DEFAULT_FALLBACK_TITLE)
        self.assertLess(elapsed, 0.8)
        self.assertGreaterEqual(elapsed, 0.1)
        self.assertEqual(len(transport.calls), 1)

    async def test_total_budget_covers_title_retry_call(self) -> None:
        raw_payload = json.dumps(
            {
                "choices": [
                    {
                        "message": {
                            "content": json.dumps(
                                {"titles": ["旧磁带"]}, ensure_ascii=False
                            )
                        }
                    }
                ]
            },
            ensure_ascii=False,
        ).encode("utf-8")

        async def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, idx: int
        ) -> httpx.Response:
            if idx == 1:
                return _ok_titles("AI生成", "GPT-4", "Qwen2")
            return httpx.Response(
                200,
                headers={"content-type": "application/json"},
                stream=_SlowTrickleStream(raw_payload, chunks=20, delay=0.05),
            )

        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport, timeout=5.0) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="test-model",
                timeout_s=5.0,
                total_budget_s=0.3,
                http_client=client,
            )
            started = time.monotonic()
            result = await gen.generate(
                {
                    "id": "req-retry-budget",
                    "source_type": "text",
                    "prompt": "雨夜城市民谣，窗外细雨与暖黄台灯",
                    "language": "zh",
                    "target_duration_sec": 60,
                    "recent_titles": [],
                }
            )
            elapsed = time.monotonic() - started
        self.assertEqual(result.title_source, "fallback")
        self.assertLess(elapsed, 0.8)
        self.assertEqual(len(transport.calls), 2)

    async def test_circuit_breaker_opens_fast_falls_back_and_recovers(self) -> None:
        clock = _FakeClock()
        state = {"fail": True}

        def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            if state["fail"]:
                raise httpx.ConnectError("down", request=_req)
            return _ok_titles("Old Cassette", "Hallway Motion Light")

        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="test-model",
                failure_threshold=2,
                failure_cooldown_s=60.0,
                clock=clock,
                http_client=client,
                timeout_s=1.0,
            )
            task = {
                "id": "req-breaker",
                "source_type": "text",
                "prompt": "雨夜城市民谣，窗外细雨与暖黄台灯",
                "language": "zh",
                "target_duration_sec": 60,
                "recent_titles": [],
            }
            with self.assertLogs("ai-radio.text-model", level="WARNING") as logs:
                r1 = await gen.generate(task)
                r2 = await gen.generate(task)
                self.assertEqual(len(transport.calls), 2)
                self.assertEqual(r1.title_source, "fallback")
                self.assertEqual(r2.title_source, "fallback")

                r3 = await gen.generate(task)
                r4 = await gen.generate(task)
                self.assertEqual(len(transport.calls), 2)
                self.assertEqual(r3.title_source, "fallback")
                self.assertEqual(r4.title_source, "fallback")
                self.assertEqual(
                    [record.track_copy_reason for record in logs.records[-2:]],
                    ["circuit_open", "circuit_open"],
                )
                self.assertTrue(logs.records[-1].track_copy_circuit_open)
                self.assertTrue(logs.records[-1].event == "track_copy_fallback")

                clock.advance(60.0)
                r5 = await gen.generate(task)
                self.assertEqual(len(transport.calls), 3)
                self.assertEqual(r5.title_source, "fallback")
                r6 = await gen.generate(task)
                self.assertEqual(len(transport.calls), 3)
                self.assertEqual(r6.title_source, "fallback")

                state["fail"] = False
                clock.advance(60.0)
                r7 = await gen.generate(task)
                self.assertEqual(len(transport.calls), 4)
                self.assertEqual(r7.title_source, "llm")
                self.assertEqual(gen._consecutive_failures, 0)
                r8 = await gen.generate(task)
                self.assertEqual(len(transport.calls), 5)
                self.assertEqual(r8.title_source, "llm")

    async def test_fallback_warning_is_structured_and_redacts_sensitive_payload(self) -> None:
        secret_prompt = "这是一段绝不应完整写入日志的长提示词，包含内部计划与私密内容"
        secret_lyrics = "这是听众手写的私密歌词，不应出现在警告日志中"
        api_key = "sk-live-very-secret-key-123"

        def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            return httpx.Response(500, json={"error": "unavailable"})

        task = {
            "id": "req-redact",
            "source_type": "text",
            "prompt": secret_prompt,
            "lyrics": secret_lyrics,
            "language": "zh",
            "target_duration_sec": 60,
            "recent_titles": [],
        }
        with self.assertLogs("ai-radio.text-model", level="WARNING") as logs:
            result, _ = await self._generate_with_handler(
                handler, task, api_key=api_key, timeout_s=1.0
            )
        self.assertEqual(result.title_source, "fallback")
        self.assertEqual(result.lyrics, secret_lyrics)
        record = logs.records[-1]
        self.assertEqual(record.event, "track_copy_fallback")
        self.assertEqual(record.track_copy_request_id, "req-redact")
        self.assertEqual(record.track_copy_reason, "http_status_500")
        self.assertEqual(record.track_copy_consecutive_failures, 1)
        self.assertFalse(record.track_copy_circuit_open)
        self.assertIn("title=", record.getMessage())
        dumped = record.getMessage() + " " + repr(record.__dict__)
        for secret in (secret_prompt, secret_lyrics, api_key):
            self.assertNotIn(secret, dumped)

    async def test_models_probe_cached_after_success(self) -> None:
        calls: list[str] = []

        def handler(
            req: httpx.Request, body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            calls.append(f"{req.method} {req.url.path}")
            if req.method == "GET":
                return httpx.Response(200, json={"data": [{"id": "probe-model"}]})
            assert body is not None
            self.assertEqual(body.get("model"), "probe-model")
            return _ok_titles("Old Cassette", "Hallway Motion Light")

        task = {
            "id": "req-probe-cache",
            "source_type": "text",
            "prompt": "雨夜城市民谣",
            "language": "zh",
            "target_duration_sec": 60,
            "recent_titles": [],
        }
        transport = _StubTransport(handler)
        async with httpx.AsyncClient(transport=transport) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="",
                lyrics_mode="off",
                http_client=client,
            )
            r1 = await gen.generate(task)
            r2 = await gen.generate({**task, "id": "req-probe-cache-2"})
            r3 = await gen.generate({**task, "id": "req-probe-cache-3"})
        self.assertEqual(r1.title_source, "llm")
        self.assertEqual(r2.title_source, "llm")
        self.assertEqual(r3.title_source, "llm")
        self.assertEqual(
            calls,
            [
                "GET /v1/models",
                "POST /v1/chat/completions",
                "POST /v1/chat/completions",
                "POST /v1/chat/completions",
            ],
        )

    async def test_models_probe_failure_backs_off(self) -> None:
        clock = _FakeClock()
        calls = 0

        def handler(
            req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            nonlocal calls
            calls += 1
            raise httpx.ConnectError("models down", request=req)

        task = {
            "id": "req-probe-backoff",
            "source_type": "text",
            "prompt": "雨夜城市民谣",
            "language": "zh",
            "target_duration_sec": 60,
            "recent_titles": [],
        }
        async with httpx.AsyncClient(transport=_StubTransport(handler)) as client:
            gen = TrackCopyGenerator(
                enabled=True,
                base_url="http://127.0.0.1:8000/v1",
                model_name="",
                failure_threshold=5,
                failure_cooldown_s=60.0,
                model_probe_backoff_s=10.0,
                clock=clock,
                timeout_s=1.0,
                http_client=client,
            )
            r1 = await gen.generate(task)
            self.assertEqual(r1.title_source, "fallback")
            self.assertEqual(calls, 1)
            self.assertEqual(gen._consecutive_failures, 1)

            r2 = await gen.generate(task)
            self.assertEqual(r2.title_source, "fallback")
            self.assertEqual(calls, 1)
            self.assertEqual(gen._consecutive_failures, 1)

            clock.advance(9.9)
            await gen.generate(task)
            self.assertEqual(calls, 1)

            clock.advance(0.1)
            await gen.generate(task)
            self.assertEqual(calls, 2)
            self.assertEqual(gen._consecutive_failures, 2)

            clock.advance(19.9)
            await gen.generate(task)
            self.assertEqual(calls, 2)

            clock.advance(0.1)
            await gen.generate(task)
            self.assertEqual(calls, 3)
            self.assertEqual(gen._consecutive_failures, 3)

    def test_anchor_deck_is_without_replacement_and_avoids_adjacent_repeats(self) -> None:
        gen = TrackCopyGenerator(enabled=False, base_url="http://127.0.0.1:8000/v1")
        rng = random.Random(0)
        first_cycle = [
            gen._pick_anchor_and_pattern(rng)[0] for _ in range(len(CREATIVE_ANCHORS))
        ]
        self.assertEqual(len(set(first_cycle)), len(CREATIVE_ANCHORS))
        self.assertEqual(set(first_cycle), set(CREATIVE_ANCHORS))
        sequence = first_cycle + [
            gen._pick_anchor_and_pattern(rng)[0] for _ in range(50)
        ]
        for previous, current in zip(sequence, sequence[1:]):
            self.assertNotEqual(previous, current)
        self.assertEqual(set(sequence), set(CREATIVE_ANCHORS))
        patterns = [
            gen._pick_anchor_and_pattern(rng)[1] for _ in range(len(TITLE_PATTERNS))
        ]
        self.assertEqual(set(patterns), set(TITLE_PATTERNS))

    async def test_invalid_model_payloads_and_non_string_types_fall_back(self) -> None:
        cases: list[tuple[str, Any]] = [
            ("invalid-json-content", lambda: _chat_json("not-json")),
            ("root-list-content", lambda: _chat_json(["雨夜灯火"])),
            (
                "non-string-content",
                lambda: httpx.Response(
                    200,
                    json={"choices": [{"message": {"content": {"titles": ["雨夜灯火"]}}}]},
                ),
            ),
            (
                "missing-choices",
                lambda: httpx.Response(200, json={"choices": []}),
            ),
            (
                "non-list-titles",
                lambda: _chat_json({"titles": "雨夜灯火"}),
            ),
            (
                "non-string-title-items",
                lambda: _chat_json(
                    {"titles": [{"title": "雨夜灯火"}, ["雨夜灯火"], 123, None]}
                ),
            ),
        ]
        base_task = {
            "id": "req-invalid-payload",
            "source_type": "text",
            "prompt": "雨夜城市民谣，窗外细雨与暖黄台灯",
            "language": "zh",
            "target_duration_sec": 60,
            "recent_titles": [],
        }
        for name, response_factory in cases:
            with self.subTest(name=name):
                async def handler(
                    _req: httpx.Request,
                    _body: dict[str, Any] | None,
                    _idx: int,
                    factory: Any = response_factory,
                ) -> httpx.Response:
                    return factory()

                result, _ = await self._generate_with_handler(
                    handler, base_task, lyrics_mode="off", timeout_s=1.0
                )
                self.assertEqual(result.title_source, "fallback")
                self.assertTrue(is_valid_title(result.title))
                self.assertEqual(result.title, DEFAULT_FALLBACK_TITLE)

    async def test_lyrics_invalid_payload_discarded_but_title_still_used(self) -> None:
        parsed = {
            "titles": ["Old Cassette", "Hallway Motion Light", "Streetlight Puddle"],
            "verse1": ["细雨敲着玻璃窗\n第二行", "桌角台灯还没关", "旧磁带转了一圈"],
            "chorus": ["别急着收起雨伞", "街口还有亮着的灯", "今晚慢一点回家"],
            "verse2": ["风把帘子吹起来", "杯口还剩半口温热", "远方地铁刚刚过站"],
        }

        async def handler(
            _req: httpx.Request, _body: dict[str, Any] | None, _idx: int
        ) -> httpx.Response:
            return _chat_json(parsed)

        result, _ = await self._generate_with_handler(
            handler,
            {
                "id": "req-bad-lyrics",
                "source_type": "text",
                "prompt": "雨夜城市民谣",
                "language": "zh",
                "target_duration_sec": 60,
                "recent_titles": [],
            },
            lyrics_mode="requested_only",
            lyrics_probability=1.0,
        )
        self.assertEqual(result.title_source, "llm")
        self.assertIsNone(result.lyrics)
        self.assertEqual(result.lyrics_source, "none")


if __name__ == "__main__":
    unittest.main()
