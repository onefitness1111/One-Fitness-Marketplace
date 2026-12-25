// Compile-time switches for features that are fully built but temporarily
// hidden. Flip a flag to true to turn that feature back on. No database
// change is needed.

// Beep Your Coach — Spot-only. During a coach-led live session the client
// sees a one-tap "Need a spot?" card. The coach still gets the Realtime
// alert overlay, alert sounds, the 10-second re-buzz for an unacknowledged
// Spot, beep push handling, and the Customize Platform "alert sounds"
// section.
//
// Help and Done stay on the BeepKind model so older rows and the database
// keep working; the client UI only sends Spot. Set this to `false` to hide
// the feature again. No database change is needed.
const bool kBeepYourCoachEnabled = true;
