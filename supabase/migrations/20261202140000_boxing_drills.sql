-- Boxing drill library.
-- NOT APPLIED. This file is in the repo only. Do not run it against the
-- live project from an agent or a deploy step. Coach Chris runs migrations
-- himself when he is ready.
--
-- The app already shows these ten drills, so the timer and the builder
-- work before this file is run. Running it copies them into public.exercises
-- (the same table as the gym library) so a coach can edit them like any
-- other exercise. Ids match the ones built into the app. ON CONFLICT does
-- nothing, so a drill a coach already saved is left alone.

insert into public.exercises (id, data)
values
  (
    'boxing-speed-endurance',
    '{"id":"boxing-speed-endurance","name":"Speed & Endurance","library":"boxing","description":"Fast punches and steady movement to build a long gas tank.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-power-punches',
    '{"id":"boxing-power-punches","name":"Power Punches","library":"boxing","description":"Heavy shots with the hip and shoulder behind each punch.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-combos',
    '{"id":"boxing-combos","name":"Combos","library":"boxing","description":"Linked punches in order, then reset and go again.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-conditioning',
    '{"id":"boxing-conditioning","name":"Conditioning","library":"boxing","description":"Full-body work between the bells so the round stays hard.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-footwork',
    '{"id":"boxing-footwork","name":"Footwork","library":"boxing","description":"Steps, pivots, and angles without dropping the hands.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-general',
    '{"id":"boxing-general","name":"Boxing drills (general)","library":"boxing","description":"A mixed round of punches, defense, and movement.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-jab-cross',
    '{"id":"boxing-jab-cross","name":"Jab-Cross","library":"boxing","description":"The one-two, thrown clean and brought back to the guard.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-defense-slips',
    '{"id":"boxing-defense-slips","name":"Defense & Slips","library":"boxing","description":"Slips, rolls, and blocks, then back to the stance.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-heavy-bag',
    '{"id":"boxing-heavy-bag","name":"Heavy Bag","library":"boxing","description":"Power and rhythm on the bag for the full round.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  ),
  (
    'boxing-shadowboxing',
    '{"id":"boxing-shadowboxing","name":"Shadowboxing","library":"boxing","description":"Hands, feet, and balance with no bag in the way.","movementPattern":"Conditioning","primaryMuscle":"Boxing","equipmentIds":[]}'::jsonb
  )
on conflict (id) do nothing;
