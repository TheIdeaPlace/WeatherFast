"""Works out how to update a list of lines in place. No wx, so it can be tested.

Parts of the Full Weather report arrive separately (alerts, the forecast, the
detailed forecast) while someone may already be reading it. Rebuilding the list
for each one moves the selection and makes a screen reader read the line again,
so only the rows that changed are touched.
"""

from difflib import SequenceMatcher


def plan(old, new, selected):
    """``(edits, selection)`` to turn the rows ``old`` into ``new``.

    ``edits`` are ``(start, end, rows)``: replace old[start:end] with ``rows``.
    They're in order from the end of the list, so earlier positions stay right.
    ``selection`` is where the selected row went. If that row was replaced, it's
    the row in its place, so a "Loading..." row gives way to what loaded.
    """
    edits, selection = [], selected
    for tag, i1, i2, j1, j2 in SequenceMatcher(None, old, new, autojunk=False).get_opcodes():
        inside = i1 <= selected < i2
        if tag == "equal":
            if inside:
                selection = j1 + selected - i1
            continue
        edits.append((i1, i2, new[j1:j2]))
        if inside:
            selection = j1 + min(selected - i1, max(j2 - j1 - 1, 0))
    return edits[::-1], max(0, min(selection, len(new) - 1))
