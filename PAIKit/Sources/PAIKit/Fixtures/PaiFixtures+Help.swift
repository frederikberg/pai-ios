import Foundation

/// `GET /api/help?client=ios`, as the server answered a guest and the owner. The owner's name in
/// the server's words is replaced by "the owner".
extension PaiFixtures {
    public static let helpGuest: String = #"""
        {
          "guide": [
            {
              "id": "welcome",
              "title": "Hi, this is PAI",
              "text": "An AI assistant you can talk to. It runs on the owner's computer, in a space of its own just for you.",
              "symbol": "welcome",
              "entries": []
            },
            {
              "id": "talk",
              "title": "Start a session and talk",
              "text": "Every conversation is a session. Start one with New session, then type, or press the microphone and speak.",
              "symbol": "new-session",
              "entries": []
            },
            {
              "id": "states",
              "title": "The dot says what it is doing",
              "text": "Each session in the list has a coloured dot.",
              "symbol": null,
              "entries": [
                {
                  "id": "state-working",
                  "name": "Working",
                  "text": "PAI is busy with your message. You can close the app meanwhile; it carries on.",
                  "symbol": "state:working",
                  "app": null
                },
                {
                  "id": "state-done",
                  "name": "Done",
                  "text": "PAI has answered and waits for your next message.",
                  "symbol": "state:done",
                  "app": null
                },
                {
                  "id": "state-blocked",
                  "name": "Waiting on you",
                  "text": "PAI asked you something and cannot go on until you answer.",
                  "symbol": "state:blocked",
                  "app": null
                },
                {
                  "id": "state-closed",
                  "name": "Closed",
                  "text": "Nothing is running. Write to it and it picks up where it left off. Sessions close by themselves after a quiet while.",
                  "symbol": "state:closed",
                  "app": null
                }
              ]
            },
            {
              "id": "apps",
              "title": "Your apps",
              "text": "Todos, Alarm, Weather and more are one tap away under Apps.",
              "symbol": "apps",
              "entries": []
            },
            {
              "id": "help",
              "title": "Help is always there",
              "text": "Settings › Help explains every sign and word in PAI. The heart in a session sends the owner feedback.",
              "symbol": "settings",
              "entries": []
            }
          ],
          "sections": [
            {
              "id": "about",
              "title": "What PAI is",
              "lead": "PAI is an AI assistant you talk to in writing or by voice: Claude, made by Anthropic, running on the owner's computer.",
              "entries": [
                {
                  "id": "session",
                  "name": "Session",
                  "text": "One conversation with PAI. Start as many as you like; each keeps its own thread.",
                  "symbol": "new-session",
                  "app": null
                },
                {
                  "id": "own-space",
                  "name": "Your own space",
                  "text": "Your sessions, your files and what PAI remembers from them stay in a space of your own, apart from other people's.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "memory",
                  "name": "Memory",
                  "text": "PAI remembers what you talked about in earlier sessions and looks it up when it helps.",
                  "symbol": null,
                  "app": null
                }
              ]
            },
            {
              "id": "sessions",
              "title": "Sessions",
              "lead": "Every conversation is a session. The dot beside each one says what it is doing.",
              "entries": [
                {
                  "id": "new-session",
                  "name": "New session",
                  "text": "Starts a fresh conversation. Write your first message and send it; PAI names the session by itself.",
                  "symbol": "new-session",
                  "app": null
                },
                {
                  "id": "state-working",
                  "name": "Working",
                  "text": "PAI is busy with your message. You can close the app meanwhile; it carries on.",
                  "symbol": "state:working",
                  "app": null
                },
                {
                  "id": "state-done",
                  "name": "Done",
                  "text": "PAI has answered and waits for your next message.",
                  "symbol": "state:done",
                  "app": null
                },
                {
                  "id": "state-blocked",
                  "name": "Waiting on you",
                  "text": "PAI asked you something and cannot go on until you answer.",
                  "symbol": "state:blocked",
                  "app": null
                },
                {
                  "id": "state-error",
                  "name": "Needs attention",
                  "text": "Something went wrong in this session. Open it to see what happened.",
                  "symbol": "state:error",
                  "app": null
                },
                {
                  "id": "state-starting",
                  "name": "Starting",
                  "text": "The session is being set up. This takes a few seconds.",
                  "symbol": "state:starting",
                  "app": null
                },
                {
                  "id": "state-closed",
                  "name": "Closed",
                  "text": "Nothing is running. Write to it and it picks up where it left off. Sessions close by themselves after a quiet while.",
                  "symbol": "state:closed",
                  "app": null
                },
                {
                  "id": "pin",
                  "name": "Pin",
                  "text": "Keeps a session at the top of the list.",
                  "symbol": "pin",
                  "app": null
                },
                {
                  "id": "folder",
                  "name": "Folder",
                  "text": "Starts a session in one folder of your space, so PAI works with the files in it. A star marks a favourite folder.",
                  "symbol": "folder",
                  "app": null
                },
                {
                  "id": "no-memory",
                  "name": "No memory",
                  "text": "A session that reads nothing PAI remembers and leaves nothing behind: once it is closed, it is deleted for good.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "model",
                  "name": "Model and thinking",
                  "text": "Which Claude model answers, and how long it thinks first. The default fits almost always.",
                  "symbol": null,
                  "app": null
                }
              ]
            },
            {
              "id": "talking",
              "title": "Writing and talking",
              "lead": "Write in the box at the bottom of a session, or speak.",
              "entries": [
                {
                  "id": "send",
                  "name": "Send",
                  "text": "Sends your message. While PAI is still busy, it waits and is handed over as soon as PAI is free.",
                  "symbol": "send",
                  "app": null
                },
                {
                  "id": "dictate",
                  "name": "Microphone",
                  "text": "Speak instead of typing: your words appear in the box as text. Stop, read it over, then send.",
                  "symbol": "microphone",
                  "app": null
                },
                {
                  "id": "holding-silence",
                  "name": "Rec · holding silence",
                  "text": "You are quiet, so nothing is being sent. It still listens and goes on the moment you speak.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "muted",
                  "name": "Muted",
                  "text": "The recording is paused and hears nothing until you unmute it.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "listen",
                  "name": "Listen",
                  "text": "Reads a reply aloud. Pick the voice and speed in Settings › Voices.",
                  "symbol": "listen",
                  "app": null
                },
                {
                  "id": "plus-menu",
                  "name": "The + menu",
                  "text": "Adds photos and files to your message. Below them are actions for a session that is running.",
                  "symbol": "attach",
                  "app": null
                },
                {
                  "id": "cancel",
                  "name": "Cancel",
                  "text": "Stops what PAI is doing right now.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "undo-send",
                  "name": "Undo send",
                  "text": "Takes back messages PAI has not picked up yet. They go back into the box.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "send-now",
                  "name": "Send now",
                  "text": "Hands your waiting message to PAI at once, instead of after its current step.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "background",
                  "name": "Move to background",
                  "text": "Lets a long task keep running in the background, so PAI can read your message meanwhile.",
                  "symbol": null,
                  "app": null
                }
              ]
            },
            {
              "id": "questions",
              "title": "Questions from PAI",
              "lead": "When PAI needs a choice from you, it asks with a card of answers instead of plain text.",
              "entries": [
                {
                  "id": "decision",
                  "name": "Question card",
                  "text": "Tap an answer to put it into your message; it reaches PAI when you send. \"In your message\" marks an answer that is waiting to go.",
                  "symbol": "decision",
                  "app": null
                },
                {
                  "id": "blocks",
                  "name": "blocks",
                  "text": "PAI waits for this answer before it goes on.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "todo",
                  "name": "Todo",
                  "text": "Turns the question into a todo in your list, for later.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "dismiss",
                  "name": "Dismiss",
                  "text": "Puts the question away without answering it.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "transfer",
                  "name": "Transfer",
                  "text": "Hands the question over to another session.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "open-items",
                  "name": "Open items",
                  "text": "Every question still waiting for you, from all sessions, in one list.",
                  "symbol": null,
                  "app": null
                }
              ]
            },
            {
              "id": "apps",
              "title": "Apps",
              "lead": "Small apps beside your sessions.",
              "entries": [
                {
                  "id": "apps",
                  "name": "Apps",
                  "text": "Opens your apps from anywhere in PAI.",
                  "symbol": "apps",
                  "app": null
                },
                {
                  "id": "todos",
                  "name": "Todos",
                  "text": "Lists of things to do, your own or shared with others.",
                  "symbol": "app:todos",
                  "app": "todos"
                },
                {
                  "id": "alarm",
                  "name": "Alarm",
                  "text": "One-off alarms that ring on your phone until you stop them.",
                  "symbol": "app:alarm",
                  "app": "alarm"
                },
                {
                  "id": "weather",
                  "name": "Weather",
                  "text": "Rain in the next hour and the next twelve where you are, and the forecast. A percentage is the chance of rain.",
                  "symbol": "app:weather",
                  "app": "weather"
                },
                {
                  "id": "usage",
                  "name": "Usage",
                  "text": "How much of the Claude plan behind PAI is used. Everyone shares it.",
                  "symbol": "app:usage",
                  "app": "usage"
                },
                {
                  "id": "reports",
                  "name": "Reports",
                  "text": "Longer pages PAI wrote for you to read in your own time, like a plan or a summary.",
                  "symbol": "app:reports",
                  "app": "reports"
                },
                {
                  "id": "notifications",
                  "name": "Notifications",
                  "text": "Everything PAI told you, kept in one list. The bell opens it; its number counts what you have not read.",
                  "symbol": "app:notifications",
                  "app": "notifications"
                },
                {
                  "id": "magic",
                  "name": "Magic",
                  "text": "Your Magic decks, an online table to play on, and a referee to ask.",
                  "symbol": "app:magic",
                  "app": "magic"
                }
              ]
            },
            {
              "id": "signs",
              "title": "Signs and numbers",
              "lead": "The small marks at the top of a screen and in the Usage app.",
              "entries": [
                {
                  "id": "bell",
                  "name": "Bell",
                  "text": "Notifications. The number counts what you have not read yet.",
                  "symbol": "bell",
                  "app": null
                },
                {
                  "id": "settings",
                  "name": "Settings",
                  "text": "Notifications, looks, voices, your devices, and this Help.",
                  "symbol": "settings",
                  "app": null
                },
                {
                  "id": "feedback",
                  "name": "Heart",
                  "text": "Feedback: tell the owner what works, what does not, or what you wish for. He reads it, and PAI may keep it in mind as how you like things.",
                  "symbol": "feedback",
                  "app": null
                },
                {
                  "id": "guest-usage",
                  "name": "Hourglass with a percent",
                  "text": "How much of the guests' share of the week is used, by all guests together. The colour is where it is heading: green on track, yellow or orange close to the limit, red over it. Nothing stops when it is full.",
                  "symbol": "guest-usage",
                  "app": null
                },
                {
                  "id": "plan-alert",
                  "name": "Warning sign",
                  "text": "The plan itself is nearly full. Work may slow down or stop for everyone until it resets.",
                  "symbol": "plan-alert",
                  "app": null
                },
                {
                  "id": "windows",
                  "name": "5-hour and 7-day",
                  "text": "The plan's two limits: how much can be used within five hours and within a week.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "model-window",
                  "name": "7-day Fable",
                  "text": "A weekly limit for one Claude model, Fable, which counts on its own besides the plan's week.",
                  "symbol": null,
                  "app": null
                }
              ]
            }
          ]
        }
        """#

    public static let helpOwner: String = #"""
        {
          "guide": [
            {
              "id": "welcome-owner",
              "title": "Welcome to PAI",
              "text": "Your sessions, apps and memory in one place. A few short cards show where things are.",
              "symbol": "welcome",
              "entries": []
            },
            {
              "id": "talk",
              "title": "Start a session and talk",
              "text": "Every conversation is a session. Start one with New session, then type, or press the microphone and speak.",
              "symbol": "new-session",
              "entries": []
            },
            {
              "id": "states",
              "title": "The dot says what it is doing",
              "text": "Each session in the list has a coloured dot.",
              "symbol": null,
              "entries": [
                {
                  "id": "state-working",
                  "name": "Working",
                  "text": "PAI is busy with your message. You can close the app meanwhile; it carries on.",
                  "symbol": "state:working",
                  "app": null
                },
                {
                  "id": "state-done",
                  "name": "Done",
                  "text": "PAI has answered and waits for your next message.",
                  "symbol": "state:done",
                  "app": null
                },
                {
                  "id": "state-blocked",
                  "name": "Waiting on you",
                  "text": "PAI asked you something and cannot go on until you answer.",
                  "symbol": "state:blocked",
                  "app": null
                },
                {
                  "id": "state-closed",
                  "name": "Closed",
                  "text": "Nothing is running. Write to it and it picks up where it left off. Sessions close by themselves after a quiet while.",
                  "symbol": "state:closed",
                  "app": null
                }
              ]
            },
            {
              "id": "apps",
              "title": "Your apps",
              "text": "Todos, Alarm, Weather and more are one tap away under Apps.",
              "symbol": "apps",
              "entries": []
            },
            {
              "id": "help-owner",
              "title": "Help is always there",
              "text": "Settings › Help explains every sign and word, and opens this guide again.",
              "symbol": "settings",
              "entries": []
            }
          ],
          "sections": [
            {
              "id": "about",
              "title": "What PAI is",
              "lead": "PAI is an AI assistant you talk to in writing or by voice: Claude, made by Anthropic, running on the owner's computer.",
              "entries": [
                {
                  "id": "session",
                  "name": "Session",
                  "text": "One conversation with PAI. Start as many as you like; each keeps its own thread.",
                  "symbol": "new-session",
                  "app": null
                },
                {
                  "id": "memory",
                  "name": "Memory",
                  "text": "PAI remembers what you talked about in earlier sessions and looks it up when it helps.",
                  "symbol": null,
                  "app": null
                }
              ]
            },
            {
              "id": "sessions",
              "title": "Sessions",
              "lead": "Every conversation is a session. The dot beside each one says what it is doing.",
              "entries": [
                {
                  "id": "new-session",
                  "name": "New session",
                  "text": "Starts a fresh conversation. Write your first message and send it; PAI names the session by itself.",
                  "symbol": "new-session",
                  "app": null
                },
                {
                  "id": "state-working",
                  "name": "Working",
                  "text": "PAI is busy with your message. You can close the app meanwhile; it carries on.",
                  "symbol": "state:working",
                  "app": null
                },
                {
                  "id": "state-done",
                  "name": "Done",
                  "text": "PAI has answered and waits for your next message.",
                  "symbol": "state:done",
                  "app": null
                },
                {
                  "id": "state-blocked",
                  "name": "Waiting on you",
                  "text": "PAI asked you something and cannot go on until you answer.",
                  "symbol": "state:blocked",
                  "app": null
                },
                {
                  "id": "state-error",
                  "name": "Needs attention",
                  "text": "Something went wrong in this session. Open it to see what happened.",
                  "symbol": "state:error",
                  "app": null
                },
                {
                  "id": "state-starting",
                  "name": "Starting",
                  "text": "The session is being set up. This takes a few seconds.",
                  "symbol": "state:starting",
                  "app": null
                },
                {
                  "id": "state-closed",
                  "name": "Closed",
                  "text": "Nothing is running. Write to it and it picks up where it left off. Sessions close by themselves after a quiet while.",
                  "symbol": "state:closed",
                  "app": null
                },
                {
                  "id": "pin",
                  "name": "Pin",
                  "text": "Keeps a session at the top of the list.",
                  "symbol": "pin",
                  "app": null
                },
                {
                  "id": "no-memory",
                  "name": "No memory",
                  "text": "A session that reads nothing PAI remembers and leaves nothing behind: once it is closed, it is deleted for good.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "model",
                  "name": "Model and thinking",
                  "text": "Which Claude model answers, and how long it thinks first. The default fits almost always.",
                  "symbol": null,
                  "app": null
                }
              ]
            },
            {
              "id": "talking",
              "title": "Writing and talking",
              "lead": "Write in the box at the bottom of a session, or speak.",
              "entries": [
                {
                  "id": "send",
                  "name": "Send",
                  "text": "Sends your message. While PAI is still busy, it waits and is handed over as soon as PAI is free.",
                  "symbol": "send",
                  "app": null
                },
                {
                  "id": "dictate",
                  "name": "Microphone",
                  "text": "Speak instead of typing: your words appear in the box as text. Stop, read it over, then send.",
                  "symbol": "microphone",
                  "app": null
                },
                {
                  "id": "holding-silence",
                  "name": "Rec · holding silence",
                  "text": "You are quiet, so nothing is being sent. It still listens and goes on the moment you speak.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "muted",
                  "name": "Muted",
                  "text": "The recording is paused and hears nothing until you unmute it.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "listen",
                  "name": "Listen",
                  "text": "Reads a reply aloud. Pick the voice and speed in Settings › Voices.",
                  "symbol": "listen",
                  "app": null
                },
                {
                  "id": "plus-menu",
                  "name": "The + menu",
                  "text": "Adds photos and files to your message. Below them are actions for a session that is running.",
                  "symbol": "attach",
                  "app": null
                },
                {
                  "id": "cancel",
                  "name": "Cancel",
                  "text": "Stops what PAI is doing right now.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "undo-send",
                  "name": "Undo send",
                  "text": "Takes back messages PAI has not picked up yet. They go back into the box.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "send-now",
                  "name": "Send now",
                  "text": "Hands your waiting message to PAI at once, instead of after its current step.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "background",
                  "name": "Move to background",
                  "text": "Lets a long task keep running in the background, so PAI can read your message meanwhile.",
                  "symbol": null,
                  "app": null
                }
              ]
            },
            {
              "id": "questions",
              "title": "Questions from PAI",
              "lead": "When PAI needs a choice from you, it asks with a card of answers instead of plain text.",
              "entries": [
                {
                  "id": "decision",
                  "name": "Question card",
                  "text": "Tap an answer to put it into your message; it reaches PAI when you send. \"In your message\" marks an answer that is waiting to go.",
                  "symbol": "decision",
                  "app": null
                },
                {
                  "id": "blocks",
                  "name": "blocks",
                  "text": "PAI waits for this answer before it goes on.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "todo",
                  "name": "Todo",
                  "text": "Turns the question into a todo in your list, for later.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "dismiss",
                  "name": "Dismiss",
                  "text": "Puts the question away without answering it.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "transfer",
                  "name": "Transfer",
                  "text": "Hands the question over to another session.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "open-items",
                  "name": "Open items",
                  "text": "Every question still waiting for you, from all sessions, in one list.",
                  "symbol": null,
                  "app": null
                }
              ]
            },
            {
              "id": "apps",
              "title": "Apps",
              "lead": "Small apps beside your sessions.",
              "entries": [
                {
                  "id": "apps",
                  "name": "Apps",
                  "text": "Opens your apps from anywhere in PAI.",
                  "symbol": "apps",
                  "app": null
                },
                {
                  "id": "todos",
                  "name": "Todos",
                  "text": "Lists of things to do, your own or shared with others.",
                  "symbol": "app:todos",
                  "app": "todos"
                },
                {
                  "id": "alarm",
                  "name": "Alarm",
                  "text": "One-off alarms that ring on your phone until you stop them.",
                  "symbol": "app:alarm",
                  "app": "alarm"
                },
                {
                  "id": "weather",
                  "name": "Weather",
                  "text": "Rain in the next hour and the next twelve where you are, and the forecast. A percentage is the chance of rain.",
                  "symbol": "app:weather",
                  "app": "weather"
                },
                {
                  "id": "usage",
                  "name": "Usage",
                  "text": "How much of the Claude plan behind PAI is used. Everyone shares it.",
                  "symbol": "app:usage",
                  "app": "usage"
                },
                {
                  "id": "reports",
                  "name": "Reports",
                  "text": "Longer pages PAI wrote for you to read in your own time, like a plan or a summary.",
                  "symbol": "app:reports",
                  "app": "reports"
                },
                {
                  "id": "notifications",
                  "name": "Notifications",
                  "text": "Everything PAI told you, kept in one list. The bell opens it; its number counts what you have not read.",
                  "symbol": "app:notifications",
                  "app": "notifications"
                },
                {
                  "id": "magic",
                  "name": "Magic",
                  "text": "Your Magic decks, an online table to play on, and a referee to ask.",
                  "symbol": "app:magic",
                  "app": "magic"
                },
                {
                  "id": "me",
                  "name": "Me",
                  "text": "Your day plan and your self-reports.",
                  "symbol": "app:me",
                  "app": "me"
                },
                {
                  "id": "notes",
                  "name": "Notes",
                  "text": "Your notes, to read, search and write.",
                  "symbol": "app:notes",
                  "app": "notes"
                },
                {
                  "id": "memory",
                  "name": "Memory",
                  "text": "Projects, phases and what PAI remembers, to read and search.",
                  "symbol": "app:memory",
                  "app": "memory"
                },
                {
                  "id": "arc",
                  "name": "ARC",
                  "text": "Specs that agents build from, with their rows and reports.",
                  "symbol": "app:arc",
                  "app": "arc"
                },
                {
                  "id": "scheduler",
                  "name": "Scheduler",
                  "text": "Agents that run by themselves on a schedule.",
                  "symbol": "app:scheduler",
                  "app": "scheduler"
                },
                {
                  "id": "computer",
                  "name": "Computer",
                  "text": "The voice assistant you call and talk to.",
                  "symbol": "app:computer",
                  "app": "computer"
                },
                {
                  "id": "canteen",
                  "name": "Canteen",
                  "text": "What the canteen serves this week.",
                  "symbol": "app:canteen",
                  "app": "canteen"
                },
                {
                  "id": "browser",
                  "name": "Browser",
                  "text": "The browsers agents drive, to watch or step in.",
                  "symbol": "app:browser",
                  "app": "browser"
                },
                {
                  "id": "map",
                  "name": "Map",
                  "text": "A picture of your setup that agents keep current.",
                  "symbol": "app:map",
                  "app": "map"
                }
              ]
            },
            {
              "id": "signs",
              "title": "Signs and numbers",
              "lead": "The small marks at the top of a screen and in the Usage app.",
              "entries": [
                {
                  "id": "bell",
                  "name": "Bell",
                  "text": "Notifications. The number counts what you have not read yet.",
                  "symbol": "bell",
                  "app": null
                },
                {
                  "id": "settings",
                  "name": "Settings",
                  "text": "Notifications, looks, voices, your devices, and this Help.",
                  "symbol": "settings",
                  "app": null
                },
                {
                  "id": "plan-alert",
                  "name": "Warning sign",
                  "text": "The plan itself is nearly full. Work may slow down or stop for everyone until it resets.",
                  "symbol": "plan-alert",
                  "app": null
                },
                {
                  "id": "windows",
                  "name": "5-hour and 7-day",
                  "text": "The plan's two limits: how much can be used within five hours and within a week.",
                  "symbol": null,
                  "app": null
                },
                {
                  "id": "model-window",
                  "name": "7-day Fable",
                  "text": "A weekly limit for one Claude model, Fable, which counts on its own besides the plan's week.",
                  "symbol": null,
                  "app": null
                }
              ]
            }
          ]
        }
        """#
}
