"""Every number the ranking uses. Tuned only on the tuning days in PROTOCOL.md."""
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    # Rotation: MRMS low-level azimuthal shear in 0.001 per second, averaged along the storm's motion
    along_km: float = 4.0           # this far each way, about 6 to 10 minutes of storm motion
    rot_min: float = 6.0            # weaker than this is background noise
    rot_full: float = 20.0          # this strong earns full rotation points
    storm_buffer_km: float = 6.0    # rotation must be this close to a ProbSevere storm outline
    # Points (added up; the list is sorted by the sum)
    pts_rotation: float = 35
    pts_probtor: float = 25         # full at probtor_full
    probtor_full: float = 50.0      # percent
    pts_vrot: float = 25            # full at vrot_full, only with the beam below beam_max_km
    vrot_min: float = 10.0          # m/s
    vrot_full: float = 25.0         # m/s (about 49 knots)
    beam_max_km: float = 2.0
    pts_tornado_report: float = 35  # one close tornado report; more add less each
    pts_wind_report: float = 12
    pts_funnel_report: float = 6
    pts_debris: float = 45
    pts_damage_post: float = 40     # official; less for less trusted
    pts_top_wind: float = 10        # radar wind near the ground, from 58 to 90 mph
    # Matching reports to a place
    report_km: float = 6.0
    report_min: float = 40.0        # minutes; the peak time itself is only good to 15
    # The list
    spacing_km: float = 5.0
    road_km: float = 3.0
    pool: int = 90                  # candidates that get the full check
    vel_checks: int = 45            # of those, how many get the radar check
    # Confidence groups, by points
    strong: float = 75
    fair: float = 45


DEFAULT = Settings()
