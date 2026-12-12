-- =====================================================================
-- sql/attendance_report.sql  - improvement beyond the brief: attendance
--
-- The two attendance reports over a period of CLASS dates [att_from, att_to),
-- studio time (Africa/Accra). Default: the last 30 days up to now.
--   psql -d akoma -f sql/attendance_report.sql
--   psql -d akoma -v att_from=2026-12-01 -v att_to=2027-01-01 -f sql/attendance_report.sql
-- The logic lives in two database functions (db/schema/20_attendance.sql),
-- both built on akoma.v_booking_attendance, where "no-show" is defined once:
-- an active booking in a class whose register was closed, with no valid
-- check-in. Classes without a closed register - including every booking
-- migrated from the spreadsheet - are "not recorded", never no-shows.
-- =====================================================================
\if :{?att_from} \else \set att_from '' \endif
\if :{?att_to}   \else \set att_to   '' \endif

-- A1: Attendance per member - every active member, even with no bookings in the period, worst attenders first.
SELECT member_id, full_name, recorded_classes, attended, no_shows, no_show_rate_pct,
       to_char(last_attended_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI') AS last_attended,
       not_recorded, follow_up
FROM akoma.attendance_by_member(
        coalesce(nullif(:'att_from', '')::date::timestamp AT TIME ZONE 'Africa/Accra', now() - interval '30 days'),
        coalesce(nullif(:'att_to',   '')::date::timestamp AT TIME ZONE 'Africa/Accra', now()))
ORDER BY CASE follow_up WHEN 'booked but never came' THEN 0 WHEN 'frequent no-shows' THEN 1
                        WHEN 'nothing recorded' THEN 2 ELSE 3 END,
         no_shows DESC, full_name;

-- A2: Attendance per class - every scheduled class in the period, even with no bookings, and places lost to no-shows.
SELECT session_id, class,
       to_char(starts_at AT TIME ZONE 'Africa/Accra', 'YYYY-MM-DD HH24:MI') AS starts,
       capacity, booked, attended, no_shows, register, places_lost_in_full_class
FROM akoma.attendance_by_class(
        coalesce(nullif(:'att_from', '')::date::timestamp AT TIME ZONE 'Africa/Accra', now() - interval '30 days'),
        coalesce(nullif(:'att_to',   '')::date::timestamp AT TIME ZONE 'Africa/Accra', now()))
ORDER BY starts_at, session_id;
