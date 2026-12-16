-- Each fruit has a chilling threshold, a freezing threshold, or both; a threshold that does not apply to the
-- fruit leaves its *_msec column NULL (and its *_threshold_applicable flag false).
-- above_heat plus each applicable injury time (chilling, freezing) are parts of the out-of-band time, so their
-- sum cannot exceed it. Only for fruits with both thresholds, below_freeze must also not exceed below_chill
-- (freezing threshold < chilling threshold). Batches with neither threshold are not checked.
select
    location_id,
    batch_id
from {{ ref('fct_batch_conditions') }}
where
    (chill_threshold_applicable and not freeze_threshold_applicable and (above_heat_msec + below_chill_msec) > out_band_msec)
    or (freeze_threshold_applicable and not chill_threshold_applicable and (above_heat_msec + below_freeze_msec) > out_band_msec)
    or (chill_threshold_applicable and freeze_threshold_applicable and (below_freeze_msec > below_chill_msec or (above_heat_msec + below_chill_msec + below_freeze_msec) > out_band_msec))
