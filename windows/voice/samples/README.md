`jfk.wav` is eleven seconds of John F. Kennedy's inaugural address (20 January
1961), a recording of the United States government and in the public domain. It
is the sample whisper.cpp ships. `windows/scripts/check-voice.mjs` reads it to
prove that the built engine really writes down speech.

`jfk.mp3` is the same recording, compressed. A debug build shows it as a voice
message when asked to (`NOTCHY_SMOKE_VIEW=voice`), for the Windows smoke run.
