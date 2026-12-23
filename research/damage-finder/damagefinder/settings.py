"""Every number the ranking uses. Tuned only on the tuning days in PROTOCOL.md."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    # Rotation: MRMS low-level azimuthal shear in 0.001 per second, averaged along the storm's motion
    along_km: float = 4.0           # this far each way, about 6 to 10 minutes of storm motion
    background_km: float = 15.0     # how far to each side the surroundings are averaged, then taken off, so a wide
                                    # area of noisy shear doesn't look like a hundred tracks
    rot_min: float = 4.0            # above the surroundings; weaker than this is noise
    rot_full: float = 14.0          # this far above the surroundings earns full rotation points
    storm_buffer_km: float = 6.0    # rotation must be this close to a ProbSevere storm outline
    # Points (added up; the list is sorted by the sum)
    pts_rotation: float = 35
    pts_probtor: float = 25         # full at probtor_full
    probtor_full: float = 50.0      # percent
    pts_vrot: float = 25            # full at vrot_full, only with the beam below beam_max_km
    vrot_min: float = 10.0          # m/s
    vrot_full: float = 25.0         # m/s (about 49 knots)
    beam_max_km: float = 2.0
    unconfirmed: float = 0.5        # rotation points kept when a close radar looked and saw less than vrot_min
    pts_tornado_report: float = 35  # one close tornado report; more add less each
    pts_wind_report: float = 20
    pts_funnel_report: float = 6
    pts_debris: float = 45
    pts_damage_post: float = 40     # official; less for less trusted
    pts_top_wind: float = 10        # radar wind near the ground, from 58 to 90 mph
    label_probtor: float = 10       # percent; without this or a tornado report, a spot is called wind, not tornado
    # Matching reports to a place
    report_km: float = 6.0
    report_min: float = 40.0        # minutes; the peak time itself is only good to 15
    # The list
    spacing_km: float = 5.0
    road_km: float = 3.0
    same_storm_km: float = 15.0     # a further place on a path already in the list...
    same_storm_keep: float = 0.85   # ...counts this much less for each one already listed, so other storms get a turn
    min_points: float = 25          # below this there is nothing worth a drive
    pool: int = 90                  # candidates that get the full check
    vel_checks: int = 45            # of those, how many get the radar check
    # Confidence groups, by points
    strong: float = 75
    fair: float = 45


DEFAULT = Settings()
