"""Nebraska's 93 counties: name and Census FIPS code (31 + three digits), in the Census order."""
from __future__ import annotations

_NAMES = """Adams Antelope Arthur Banner Blaine Boone Box_Butte Boyd Brown Buffalo Burt Butler Cass Cedar Chase Cherry
Cheyenne Clay Colfax Cuming Custer Dakota Dawes Dawson Deuel Dixon Dodge Douglas Dundy Fillmore Franklin Frontier Furnas
Gage Garden Garfield Gosper Grant Greeley Hall Hamilton Harlan Hayes Hitchcock Holt Hooker Howard Jefferson Johnson
Kearney Keith Keya_Paha Kimball Knox Lancaster Lincoln Logan Loup McPherson Madison Merrick Morrill Nance Nemaha
Nuckolls Otoe Pawnee Perkins Phelps Pierce Platte Polk Red_Willow Richardson Rock Saline Sarpy Saunders Scotts_Bluff
Seward Sheridan Sherman Sioux Stanton Thayer Thomas Thurston Valley Washington Wayne Webster Wheeler York"""

# name → FIPS ("Adams" → "31001"); the Census numbers Nebraska's counties 001, 003, … 185 in this order.
COUNTIES: dict[str, str] = {n.replace("_", " "): f"31{2 * i + 1:03d}" for i, n in enumerate(_NAMES.split())}
assert len(COUNTIES) == 93 and COUNTIES["York"] == "31185" and COUNTIES["Sarpy"] == "31153"


def squash(name: str) -> str:
    """"Box Butte" → "boxbutte" (for matching names in file names and link text)."""
    return "".join(ch for ch in name.lower() if ch.isalpha())
