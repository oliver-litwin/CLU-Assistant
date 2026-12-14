#!/bin/bash
# Relaunches the installed C.L.U. in demo mode: sample chats and sample
# memory only, for screenshots and presentations. Real data is untouched.
# Quit C.L.U. and open it normally to leave demo mode.
osascript -e 'tell application id "com.clu.assistant" to quit' 2>/dev/null
sleep 2
open -a "/Applications/C.L.U..app" --args --demo
