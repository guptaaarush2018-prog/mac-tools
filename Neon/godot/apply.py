"""Sets the Skyline Neon colors in a Godot 4 editor_settings-*.tres file.
Run: python3 apply.py <editor_settings.tres>   (with Godot closed: it rewrites the file on exit)
"""
import re
import sys

# fmt: off
COLORS = {
    "interface/theme/base_color":   "#140B2A",
    "interface/theme/accent_color": "#FF3CC8",
}
HL = {
    "background_color": "#140B2A", "text_color": "#E8E3FF", "text_selected_color": "#FFFFFF",
    "selection_color": "#3B2470", "current_line_color": "#1E1440", "caret_color": "#FF3CC8",
    "line_number_color": "#4A3F72", "safe_line_number_color": "#6F63A6",
    "symbol_color": "#B9A8FF", "keyword_color": "#FF3CC8", "control_flow_keyword_color": "#FF85DE",
    "base_type_color": "#82FF78", "engine_type_color": "#82FF78", "user_type_color": "#B0FFA8",
    "comment_color": "#6F63A6", "doc_comment_color": "#8C7FC0", "string_color": "#FFD078",
    "number_color": "#FF9E6E", "function_color": "#3CF0FF", "member_variable_color": "#B9A8FF",
    "completion_background_color": "#1A1036", "completion_selected_color": "#3B2470",
    "completion_existing_color": "#3CF0FF1F", "completion_font_color": "#E8E3FF",
    "completion_scroll_color": "#B9A8FF33", "completion_scroll_hovered_color": "#B9A8FF55",
    "brace_mismatch_color": "#FF4F6D", "mark_color": "#FF4F6D33",
    "word_highlighted_color": "#3CF0FF1A", "search_result_color": "#FFD07826",
    "search_result_border_color": "#FFD07855", "line_length_guideline_color": "#241A48",
    "executing_line_color": "#82FF7833", "code_folding_color": "#B9A8FF",
    "bookmark_color": "#3CF0FF", "breakpoint_color": "#FF4F6D",
    "gdscript/function_definition_color": "#3CF0FF", "gdscript/global_function_color": "#9AF7FF",
    "gdscript/node_path_color": "#FF9E6E", "gdscript/node_reference_color": "#FF9E6E",
    "gdscript/annotation_color": "#FFD23C", "gdscript/string_name_color": "#FFE3A8",
}
# fmt: on


def color(h):
    h = h.lstrip("#")
    r, g, b = (int(h[i : i + 2], 16) / 255 for i in (0, 2, 4))
    a = int(h[6:8], 16) / 255 if len(h) == 8 else 1
    return f"Color({r:.4g}, {g:.4g}, {b:.4g}, {a:.4g})"


want = {k: color(v) for k, v in COLORS.items()}
want |= {f"text_editor/theme/highlighting/{k}": color(v) for k, v in HL.items()}
want["interface/theme/preset"] = '"Custom"'
want["text_editor/theme/color_theme"] = '"Custom"'

path = sys.argv[1]
lines = open(path).read().splitlines()
start = lines.index("[resource]") + 1
done = set()
for i in range(start, len(lines)):
    m = re.match(r"^(\S+) = ", lines[i])
    if m and m.group(1) in want:
        lines[i] = f"{m.group(1)} = {want[m.group(1)]}"
        done.add(m.group(1))
lines[start:start] = [f"{k} = {v}" for k, v in want.items() if k not in done]
open(path, "w").write("\n".join(lines) + "\n")
print(f"set {len(want)} colors in {path}")
