"""Writes the made-up demo vault the video is recorded on, dated around today, replacing any earlier copy.

Usage: python3 -I Tools/video/vault.py <vault dir>
"""
import datetime
import json
import pathlib
import shutil
import sys

today = datetime.date.today()


def day(offset):
    return (today + datetime.timedelta(days=offset)).isoformat()


NOTES = {
    f"Daily Notes/{day(-2)}.md": """## Today

- [x] Pick up the dry cleaning #errands
- [x] Draft the April newsletter #work
Lunch with Priya, she recommended a bakery near the station.
""",
    f"Daily Notes/{day(-1)}.md": """## Today

- [x] Send Dana the invoice #work
- [ ] Renew the car insurance #errands
Rain all afternoon. Finished the second chapter of the book.
""",
    f"Daily Notes/{day(0)}.md": """## Today

- [ ] Review the roadmap draft #work
- [ ] Call the vet about Miso's checkup #home
Standup moved to 10:30.
""",
    "Groceries.md": """# Groceries

- [ ] Oat milk
- [ ] Two lemons
- [ ] Sourdough
- [ ] Coffee beans
""",
    "Lisbon.md": """# Lisbon in May

Five days, flying in on the 12th.

- [ ] Book the hotel in Alfama #travel
- [ ] Reserve a table at Cervejaria Ramiro #travel
- [ ] Buy a 24-hour metro card #travel

## Ideas

Tram 28 early in the morning, before the crowds. Day trip to Sintra.
""",
    "Projects/Website redesign.md": """# Website redesign

Launch target is the end of the quarter.

- [ ] Write copy for the pricing page #work
- [ ] Pick a new typeface #work
- [x] Collect screenshots of the old site #work

## Notes

Keep the home page to one screen. Fewer links in the footer.
""",
    "Projects/Garden.md": """# Garden

- [ ] Repot the fig tree #home
- [ ] Order tulip bulbs before October #home

Basil does better on the east window.
""",
    "Reading.md": """# Reading

- The Overstory
- A Philosophy of Software Design
- Piranesi
""",
    "Recipes/Shakshuka.md": """# Shakshuka

Serves two. Twenty-five minutes.

1. Soften an onion and a red pepper in olive oil.
2. Add garlic, cumin and paprika, then a tin of tomatoes.
3. Make four wells and crack in the eggs. Cover for six minutes.
""",
    "Recipes/Banana bread.md": """# Banana bread

Three very ripe bananas, 250 g flour, 100 g butter, two eggs. 50 minutes at 175 °C.
""",
}

OBSIDIAN = {"folder": "Daily Notes", "format": "YYYY-MM-DD", "autorun": True}


def main():
    vault = pathlib.Path(sys.argv[1])
    if vault.is_symlink():
        sys.exit(f"{vault} is a symlink; the demo vault must be a plain folder")
    if vault.exists():
        shutil.rmtree(vault)
    for path, text in NOTES.items():
        file = vault / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
    (vault / ".obsidian").mkdir()
    (vault / ".obsidian/daily-notes.json").write_text(json.dumps(OBSIDIAN))
    print(f"{len(NOTES)} notes in {vault}")


main()
