# Instructions for Claude (permanent — set by the user)

**Never write, change or delete code, and never build, commit or push, without asking the user's permission first —
every single time.** Answer, explain, diagnose and propose freely (reading files and running read-only checks is fine),
then ask «هل أبدأ؟» and wait for an explicit yes (e.g. «نعم», «ابدأ», «نفذ») for THAT change. Permission for one change
does not extend to the next one.

The user writes in Arabic: reply in Arabic. Read `docs/CONVERSATION_MEMORY.md` first.

**Never program UATA (full) and UATA Lite together.** Before any change, ask which app it is for: «يوتا الكامل أم يوتا لايت؟».
Both apps share the engine (`app/lib/engine/`) and the strip (`app/lib/ui/overlay/`, `app/lib/state/live_mode.dart`): when a
change would touch shared code and so reach both apps, say so plainly and ask before doing it. Lite-only code lives in
`app/lib/lite/` and `app/lib/main_lite.dart`.

**When the user chooses UATA Lite only: program the phone (Android) version only.** Do not touch the computer version:
no changes to the Python engine (`backend/`) and no Windows build work for it. Put Lite-only logic in Dart under
`app/lib/lite/` so the shared engine stays unchanged and no Python twin / parity test is needed.
