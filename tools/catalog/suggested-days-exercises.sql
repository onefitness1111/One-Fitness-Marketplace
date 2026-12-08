-- Suggested-day exercise catalog. NOT APPLIED.
--
-- This file is not a migration and not a Supabase seed. Nothing in the app,
-- `supabase db push`, or a normal deploy runs it. The workout generator
-- still works without these rows: a cardio, walk, or mobility slot falls
-- back to an exercise already in the catalog.
--
-- Apply it by hand, once, when you want the new items in the live library.
-- In the Supabase SQL editor for this project, paste this file and run it.
-- It inserts into public.exercises and does nothing if an id is already
-- there, so running it twice is safe. Do not run it from an agent or a
-- deploy step.

insert into public.exercises (id, data)
values
  (
    'ex-suggest-zone2-bike',
    '{"id":"ex-suggest-zone2-bike","name":"Zone 2 bike","movementPattern":"Conditioning","primaryMuscle":"Cardio","equipmentIds":["Bike"],"setup":"Seat height so the knee is softly bent at the bottom.","cues":"Steady pace. You can talk, a few words at a time.","coachNotes":"Gym cardio for a suggested zone 2 day. Easy effort unless the slot says steady."}'::jsonb
  ),
  (
    'ex-suggest-zone2-row',
    '{"id":"ex-suggest-zone2-row","name":"Zone 2 row","movementPattern":"Conditioning","primaryMuscle":"Cardio","equipmentIds":["Rower"],"setup":"Strap in and set the damper modest.","cues":"Long strokes, easy pace. Full sentences if the slot says easy.","coachNotes":"Use for a suggested gym cardio day."}'::jsonb
  ),
  (
    'ex-suggest-zone2-elliptical',
    '{"id":"ex-suggest-zone2-elliptical","name":"Zone 2 elliptical","movementPattern":"Conditioning","primaryMuscle":"Cardio","equipmentIds":["Elliptical"],"setup":"Light hands, tall posture.","cues":"Smooth strides. Do not lean on the handles.","coachNotes":"Low-impact gym cardio."}'::jsonb
  ),
  (
    'ex-suggest-incline-treadmill',
    '{"id":"ex-suggest-incline-treadmill","name":"Incline treadmill walk","movementPattern":"Conditioning","primaryMuscle":"Cardio","equipmentIds":["Treadmill"],"setup":"A slight incline, a pace you can hold.","cues":"Short steps. You should still be able to talk.","coachNotes":"Gym walk. Not a substitute for a lift day."}'::jsonb
  ),
  (
    'ex-suggest-stair-steady',
    '{"id":"ex-suggest-stair-steady","name":"Steady stair climber","movementPattern":"Conditioning","primaryMuscle":"Cardio","equipmentIds":["Stair Climber"],"setup":"Light grip on the rails.","cues":"Even steps. Stay tall.","coachNotes":"Gym conditioning for a zone 2 slot."}'::jsonb
  ),
  (
    'ex-suggest-bike-intervals',
    '{"id":"ex-suggest-bike-intervals","name":"Bike intervals","movementPattern":"Conditioning","primaryMuscle":"Cardio","equipmentIds":["Bike"],"setup":"Seat set before the first hard piece.","cues":"Hard pieces are only a few words. Recover easy between them.","coachNotes":"Only for a suggested intervals slot. At most one hard day."}'::jsonb
  ),
  (
    'ex-suggest-recovery-walk',
    '{"id":"ex-suggest-recovery-walk","name":"Recovery walk","movementPattern":"Conditioning","primaryMuscle":"Cardio","equipmentIds":["Treadmill"],"setup":"Flat or a tiny incline.","cues":"Easy enough for full sentences.","coachNotes":"Light extra once the week is already full, or the gentler version of a day."}'::jsonb
  ),
  (
    'ex-suggest-daily-steps',
    '{"id":"ex-suggest-daily-steps","name":"Daily steps","movementPattern":"Conditioning","primaryMuscle":"Cardio","equipmentIds":[],"setup":"A step goal for the day, not a gym session.","cues":"Spread the steps through the day. This is not tracked in the app.","coachNotes":"Recommendation only. Do not use this as a committed gym day."}'::jsonb
  ),
  (
    'ex-suggest-hip-flow',
    '{"id":"ex-suggest-hip-flow","name":"Hip mobility flow","movementPattern":"Isolation","primaryMuscle":"Core","equipmentIds":["Bodyweight"],"setup":"A mat. Move slowly.","cues":"Breathe. Stop short of pain.","coachNotes":"Mobility extra. Not a gap-filling gym day."}'::jsonb
  ),
  (
    'ex-suggest-thoracic-openers',
    '{"id":"ex-suggest-thoracic-openers","name":"Thoracic openers","movementPattern":"Isolation","primaryMuscle":"Core","equipmentIds":["Bodyweight"],"setup":"Side-lying or on all fours.","cues":"Turn the chest, not the low back.","coachNotes":"Mobility extra."}'::jsonb
  ),
  (
    'ex-suggest-ankle-rocks',
    '{"id":"ex-suggest-ankle-rocks","name":"Ankle mobility rocks","movementPattern":"Isolation","primaryMuscle":"Core","equipmentIds":["Bodyweight"],"setup":"Half-kneeling, front foot flat.","cues":"Knee tracks over the toes. Heel stays down.","coachNotes":"Mobility extra."}'::jsonb
  ),
  (
    'ex-suggest-single-leg-balance',
    '{"id":"ex-suggest-single-leg-balance","name":"Single-leg balance","movementPattern":"Isolation","primaryMuscle":"Core","equipmentIds":["Bodyweight"],"setup":"Stand by a wall if you need it.","cues":"Soft knee. Eyes forward. Switch sides.","coachNotes":"Balance extra."}'::jsonb
  ),
  (
    'ex-suggest-dead-bug',
    '{"id":"ex-suggest-dead-bug","name":"Dead bug","movementPattern":"Isolation","primaryMuscle":"Core","equipmentIds":["Bodyweight"],"setup":"On your back, ribs down.","cues":"Exhale as the arm and leg reach. Low back stays quiet.","coachNotes":"Easy core and control work for a mobility extra."}'::jsonb
  ),
  (
    'ex-suggest-worlds-greatest',
    '{"id":"ex-suggest-worlds-greatest","name":"World''s greatest stretch","movementPattern":"Isolation","primaryMuscle":"Core","equipmentIds":["Bodyweight"],"setup":"A clear strip of floor.","cues":"Long lunge, open the chest, then switch.","coachNotes":"Mobility extra. One pass each side is enough."}'::jsonb
  ),
  (
    'ex-suggest-couch-stretch',
    '{"id":"ex-suggest-couch-stretch","name":"Couch stretch","movementPattern":"Isolation","primaryMuscle":"Core","equipmentIds":["Bodyweight"],"setup":"Rear knee down, back foot up a wall or bench.","cues":"Squeeze the glute. Stay tall. Ease off if the knee complains.","coachNotes":"Hip flexor mobility. Not a lift."}'::jsonb
  )
on conflict (id) do nothing;
