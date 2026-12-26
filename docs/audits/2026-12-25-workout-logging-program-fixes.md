# Workout logging and personalized program review flags

Date: 2026-12-25  
Branch: `cursor/workout-logging-program-fixes-41c0`  
Live project (read-only, not mutated): Supabase `rivhgutksyddeckieknc`

This note records **review flags**, not confirmed corruption. No historical client records were deleted, recalculated, or rewritten. No live migration was applied.

## Live counts flagged for owner review

| Flag | Count | How to read it |
|---|---|---|
| Workout logs | 133 | Saved sessions already on client records. Display and history keep using the stored rows as written. |
| Weight-only set records | 136 | Sets that stored a weight and no completed reps. The new completion rule does **not** rewrite these rows. They still display. New saves no longer mark a strength set complete from weight alone. |
| Workouts without positive recorded reps/rounds | 10 | Includes 1 empty workout. These stay in history. New saves require a valid finish for the exercise kind. |
| Clients with multiple active programs | 3 | Approving or making a program current now archives the other active programs going forward. Existing rows are left for the owner to review. |

## How new code treats legacy rows

- Logged weights stay canonical total pounds. Display never re-converts a saved number when logging settings change.
- Older drafts keyed only by session + client + exercise still load once, then later writes use client + program + day + attempt.
- Older live rows keyed by exercise name still match by name when a prescription id is missing.
- `append_workout_log` still replaces by workout id. New attempts use a unique id, so a second workout the same day no longer overwrites the first. Legacy ids such as `live-YYYY-MM-DD-dayId` stay as stored.
- Empty or weight-only historical sets remain visible. They are not auto-completed, and they are not used as new PRs unless a later valid completed set beats the previous best.
- Multiple active programs already on a record are not auto-archived by this draft. The owner can review those 3 clients.

## Deploy notes (do not apply from this draft)

- Draft SQL: `supabase/migrations/20261225223000_workout_attempt_live_sets.sql` — adds optional `attempt_id`, allows null live-set values as clears, and scopes uniqueness when the new columns exist. Not applied.
- Edge Function comment in `generate-ai-workout-program` now matches the existing intake-only gate. Redeploy only after owner review. Physical Assessment remains required for booking regular sessions.
- `weight_suggestion.dart` was not edited.
