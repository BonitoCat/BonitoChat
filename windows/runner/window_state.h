#ifndef RUNNER_WINDOW_STATE_H_
#define RUNNER_WINDOW_STATE_H_

// Whether the window opens maximized. Reads %APPDATA%\bonitochat\, which
// lib/utils/window_start_mode.dart writes to as well.
bool ShouldStartMaximized();

// Remembers for the next start whether the window is maximized.
void SaveMaximized(bool maximized);

#endif  // RUNNER_WINDOW_STATE_H_
