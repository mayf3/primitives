"""Check which facts the four-window adapter sends to Lean.

The repository Lean gate separately checks the generated module in the kernel.
"""

import json
import unittest

from domains.video.lean.check_example import DEFAULT_EXAMPLE, lean_input, unique_object


class VideoLeanBindingTests(unittest.TestCase):
    def setUp(self):
        self.record = json.loads(DEFAULT_EXAMPLE.read_text(encoding="utf-8"),
                                 object_pairs_hook=unique_object)
        self.presentation = self.record["presentation"]
        self.events = self.presentation["event_schedule"]
        self.window = self.record["semantic"]["observation_window"]

    def test_reordering_lanes_preserves_both_simultaneous_writers(self):
        original = lean_input(self.record)
        self.events.reverse()
        self.assertEqual(lean_input(self.record), original)
        self.assertEqual(original.count("⟨(4 : Int), (7 : Int)⟩"), 2)

    def test_early_read_and_changed_window_reach_replay_obligation(self):
        # Closing totals still balance, but the first completion now overdraws.
        reader = next(event for event in self.events if event["id"] == "read-initial")
        reader["end"] = 3
        self.window.update(start=1, end=9, initial_unfinished=0, final_unfinished=3)
        code = " ".join(lean_input(self.record).split())
        self.assertIn("parsedReaders : List (Interval .schematic) := [⟨(2 : Int), (3 : Int)⟩]", code)
        args = "(1 : Int) (9 : Int) 0 parsedWriters parsedReaders"
        self.assertIn(f"Video.Prefix.replayWindow {args} = some 3", code)
        self.assertIn(f"Video.Prefix.NoOverdraft {args}", code)

    def test_completion_accounting_cannot_switch_to_read_starts(self):
        self.record["semantic"]["relations"][0]["label"] = "新段生成完毕后计入，开始读即移出"
        with self.assertRaisesRegex(ValueError, "queue membership"):
            lean_input(self.record)

    def test_text_cannot_redefine_one_completion_or_opening_stock(self):
        assumptions = self.record["semantic"]["assumptions"]
        for index, old, new in ((0, "同一工作量的一段", "同一工作量的两段"),
                                (1, "已有一段", "已有两段")):
            with self.subTest(index=index):
                original = assumptions[index]
                assumptions[index] = original.replace(old, new)
                with self.assertRaisesRegex(ValueError, "work-unit assumptions"):
                    lean_input(self.record)
                assumptions[index] = original

    def test_no_implicit_clock_fallback(self):
        for unit in (None, "", "milliseconds"):
            with self.subTest(unit=unit), self.assertRaisesRegex(ValueError, "diagram axes"):
                self.presentation["event_axis_unit"] = unit
                lean_input(self.record)
        del self.presentation["event_axis_unit"]
        self.events[0]["axis_start"] = 2
        with self.assertRaisesRegex(ValueError, "axis times"):
            lean_input(self.record)

    def test_exact_ticks_and_nonnegative_opening_stock(self):
        for end in (True, 5.0, "5"):
            with self.subTest(end=end), self.assertRaisesRegex(ValueError, "JSON integer"):
                self.events[0]["end"] = end
                lean_input(self.record)
        self.events[0]["end"] = 5
        self.window["initial_unfinished"] = -1
        with self.assertRaisesRegex(ValueError, "nonnegative"):
            lean_input(self.record)

    def test_distinct_events_must_have_distinct_ids(self):
        self.events[3]["id"] = self.events[2]["id"]
        with self.assertRaisesRegex(ValueError, "duplicate event ID"):
            lean_input(self.record)
