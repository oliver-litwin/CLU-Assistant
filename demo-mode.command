#!/bin/bash
# Relaunches the installed CLU in demo mode: sample chats and sample
# memory only, for screenshots and presentations. Real data is untouched.
# Quit CLU and open it normally to leave demo mode.
osascript -e 'tell application id "com.clu.assistant" to quit' 2>/dev/null
sleep 2
open -a "/Applications/CLU.app" --args --demo
