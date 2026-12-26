import unittest

from tool.text_organizer import organize


class TextOrganizerTests(unittest.TestCase):
    def test_none_preserves_exact_input(self):
        source = " um hello   world "
        self.assertEqual(organize(source, "none"), source)

    def test_removes_fillers_and_fixes_basic_punctuation(self):
        self.assertEqual(
            organize("um hello ,world . uh this is fine"),
            "Hello, world. This is fine",
        )

    def test_formats_explicit_ordinal_list(self):
        self.assertEqual(
            organize("First buy milk, second call Sam, finally go home"),
            "1. Buy milk\n2. Call Sam\n3. Go home",
        )

    def test_formats_explicit_bullets(self):
        self.assertEqual(
            organize("Remember new bullet call Sam new bullet send the email"),
            "Remember\n• call Sam\n• send the email",
        )

    def test_preserves_explicit_line_and_paragraph_cues(self):
        self.assertEqual(
            organize("Hello new line there new paragraph Next topic"),
            "Hello\nthere\n\nNext topic",
        )

    def test_applies_explicit_backtrack(self):
        self.assertEqual(
            organize("The meeting is at three scratch that make it four."),
            "Make it four.",
        )

    def test_medium_removes_adjacent_repeated_words(self):
        self.assertEqual(organize("I I think we should go."), "I think we should go.")

    def test_light_keeps_repetitions(self):
        self.assertEqual(organize("I I think we should go.", "light"), "I I think we should go.")

    def test_splits_known_topic_transition(self):
        self.assertEqual(
            organize("The launch is ready. On another note the budget changed."),
            "The launch is ready.\n\nOn another note the budget changed.",
        )

    def test_formats_user_moonshine_medium_example_conservatively(self):
        source = (
            "So? I think that you would be the first one to become A better one "
            "I think That you should give me a better Results from you. you see "
            "the above text was printed by moonshine medium and the results are "
            "acurate not mistakes now i want you to work on the formating style."
        )
        self.assertEqual(
            organize(source),
            "So? I think that you would be the first one to become a better one. "
            "I think that you should give me a better results from you.\n\n"
            "You see the above text was printed by Moonshine Medium and the results "
            "are acurate not mistakes. Now I want you to work on the formating style.",
        )

    def test_backtrack_discards_only_the_current_unfinished_sentence(self):
        self.assertEqual(
            organize("Keep this sentence. The time is two, actually three."),
            "Keep this sentence. Three.",
        )

    def test_formatted_numbered_list_requires_explicit_number_markers(self):
        self.assertEqual(
            organize("Please buy one apple and two oranges."),
            "Please buy one apple and two oranges.",
        )
        self.assertEqual(
            organize("Agenda: one. Budget, two. Timeline, three. Risks"),
            "Agenda:\n1. Budget\n2. Timeline\n3. Risks",
        )

    def test_converts_spoken_punctuation(self):
        self.assertEqual(
            organize("Send the report comma please"),
            "Send the report, please",
        )

    def test_formats_quotes_and_parentheses(self):
        self.assertEqual(
            organize(
                "She said open quote hello comma world close quote "
                "open parenthesis quietly close parenthesis"
            ),
            "She said “hello, world” (quietly)",
        )

    def test_capitalizes_after_sentence_restart(self):
        self.assertEqual(
            organize("The launch is ready now I think we can ship."),
            "The launch is ready. Now I think we can ship.",
        )

    def test_preserves_meaningful_like_and_common_names(self):
        self.assertEqual(
            organize("I like the name Moonshine Medium."),
            "I like the name Moonshine Medium.",
        )

    def test_invalid_cleanup_level_is_rejected(self):
        with self.assertRaises(ValueError):
            organize("Hello", "extreme")


if __name__ == "__main__":
    unittest.main()
