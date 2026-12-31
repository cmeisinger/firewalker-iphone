# Firewalker for iPhone

Read [docs/handover.md](docs/handover.md) before you start: the goal, the owner's decisions, what works, what fails and
what comes next. Update it when your work makes something in it untrue.

- If there is no `App/` folder here, the app is still on branch `claude/project-thread-4oxrj2` (pull request 1).
- Work on the app is paused until the owner says to go on.
- Anything that writes to the real pedal needs the owner's yes for that run. Test with `tools/test.sh` and the pretend pedal.
- Never add Line 6's files, and never edit `Web/screens/` by hand.
- Changes to the Pi's server go through the `firewalker` repository, with the owner's go-ahead.
