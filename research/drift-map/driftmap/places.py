"""Towns used to say where a stretch of road is, and to label the picture. (name, state, lat, lon)"""
import numpy as np

TOWNS = [
    ("Omaha", "NE", 41.26, -95.94), ("Lincoln", "NE", 40.81, -96.68), ("Norfolk", "NE", 42.03, -97.42),
    ("Columbus", "NE", 41.43, -97.37), ("Fremont", "NE", 41.43, -96.50), ("Nebraska City", "NE", 40.68, -95.86),
    ("Falls City", "NE", 40.06, -95.60), ("Beatrice", "NE", 40.27, -96.75), ("York", "NE", 40.87, -97.59),
    ("Grand Island", "NE", 40.92, -98.34), ("Kearney", "NE", 40.70, -99.08), ("O'Neill", "NE", 42.46, -98.65),
    ("North Platte", "NE", 41.14, -100.76), ("Valentine", "NE", 42.87, -100.55), ("Alliance", "NE", 42.10, -102.87),
    ("Scottsbluff", "NE", 41.87, -103.66),
    ("Sioux City", "IA", 42.50, -96.40), ("Council Bluffs", "IA", 41.26, -95.85), ("Red Oak", "IA", 41.01, -95.23),
    ("Atlantic", "IA", 41.40, -95.01), ("Harlan", "IA", 41.65, -95.33), ("Denison", "IA", 42.02, -95.36),
    ("Carroll", "IA", 42.07, -94.87), ("Storm Lake", "IA", 42.64, -95.21), ("Spencer", "IA", 43.14, -95.14),
    ("Fort Dodge", "IA", 42.50, -94.17), ("Algona", "IA", 43.07, -94.23), ("Mason City", "IA", 43.15, -93.20),
    ("Ames", "IA", 42.03, -93.62), ("Des Moines", "IA", 41.59, -93.62), ("Creston", "IA", 41.06, -94.36),
    ("Osceola", "IA", 41.03, -93.77), ("Clarinda", "IA", 40.74, -95.04), ("Lamoni", "IA", 40.62, -93.93),
    ("Ottumwa", "IA", 41.02, -92.41), ("Waterloo", "IA", 42.50, -92.34), ("Iowa Falls", "IA", 42.52, -93.25),
    ("Marshalltown", "IA", 42.05, -92.91), ("Cedar Rapids", "IA", 41.98, -91.67), ("Iowa City", "IA", 41.66, -91.53),
    ("Decorah", "IA", 43.30, -91.79), ("Dubuque", "IA", 42.50, -90.66), ("Davenport", "IA", 41.52, -90.58),
    ("Estherville", "IA", 43.40, -94.83), ("Le Mars", "IA", 42.79, -96.17), ("Sheldon", "IA", 43.18, -95.86),
    ("Worthington", "MN", 43.62, -95.60), ("Jackson", "MN", 43.62, -94.99), ("Fairmont", "MN", 43.65, -94.46),
    ("Albert Lea", "MN", 43.65, -93.37), ("Mankato", "MN", 44.16, -94.00), ("Marshall", "MN", 44.45, -95.79),
    ("Rochester", "MN", 44.02, -92.47), ("Austin", "MN", 43.67, -92.97), ("Minneapolis", "MN", 44.98, -93.27),
    ("Willmar", "MN", 45.12, -95.04), ("St. Cloud", "MN", 45.56, -94.16), ("Alexandria", "MN", 45.89, -95.38),
    ("Moorhead", "MN", 46.87, -96.77), ("Crookston", "MN", 47.77, -96.61), ("Thief River Falls", "MN", 48.12, -96.18),
    ("Bemidji", "MN", 47.47, -94.88), ("Duluth", "MN", 46.79, -92.10), ("Pipestone", "MN", 44.00, -96.32),
    ("Sioux Falls", "SD", 43.54, -96.73), ("Mitchell", "SD", 43.71, -98.03), ("Yankton", "SD", 42.87, -97.40),
    ("Brookings", "SD", 44.31, -96.80), ("Watertown", "SD", 44.90, -97.11), ("Huron", "SD", 44.36, -98.21),
    ("Aberdeen", "SD", 45.46, -98.49), ("Pierre", "SD", 44.37, -100.35), ("Rapid City", "SD", 44.08, -103.23),
    ("Mobridge", "SD", 45.54, -100.43), ("Winner", "SD", 43.38, -99.86), ("Sisseton", "SD", 45.66, -97.05),
    ("Grand Forks", "ND", 47.93, -97.03), ("Fargo", "ND", 46.88, -96.79), ("Wahpeton", "ND", 46.27, -96.61),
    ("Grafton", "ND", 48.41, -97.41), ("Devils Lake", "ND", 48.11, -98.87), ("Jamestown", "ND", 46.91, -98.71),
    ("Bismarck", "ND", 46.81, -100.78), ("Minot", "ND", 48.23, -101.30), ("Dickinson", "ND", 46.88, -102.79),
    ("Williston", "ND", 48.15, -103.62), ("Langdon", "ND", 48.76, -98.37), ("Hillsboro", "ND", 47.40, -97.06),
    ("Topeka", "KS", 39.05, -95.68), ("Manhattan", "KS", 39.18, -96.57), ("Salina", "KS", 38.84, -97.61),
    ("Hiawatha", "KS", 39.85, -95.54), ("Marysville", "KS", 39.84, -96.65), ("Concordia", "KS", 39.57, -97.66),
    ("Hays", "KS", 38.88, -99.33), ("Wichita", "KS", 37.69, -97.34), ("Dodge City", "KS", 37.75, -100.02),
    ("Goodland", "KS", 39.35, -101.71),
]
_LAT = np.array([t[2] for t in TOWNS])
_LON = np.array([t[3] for t in TOWNS])


def near(lon, lat):
    d = np.hypot((_LON - lon) * np.cos(np.radians(lat)), _LAT - lat)
    n, s, *_ = TOWNS[int(d.argmin())]
    return f"{n}, {s}"
