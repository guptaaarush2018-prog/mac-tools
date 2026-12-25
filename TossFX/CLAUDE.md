# TossFX

Custom animations for everyday Mac actions. First one: deleting a file plays the file being tossed into a trash can, or thrown into a bonfire.

Read README.md for the premise and plan.

## Rules
- Native Swift and SwiftUI/SpriteKit menu bar app. Build with Swift Package Manager.
- Animation is cosmetic only. Never delete, move or modify user files. Only observe.
- Overlay window is transparent, click-through, above other windows, and never steals focus.
- Idle CPU should be near zero.
- Ask for as few permissions as possible and explain each one.
- Test with throwaway files you create yourself.
- Keep a DEVLOG.md. No Co-Authored-By line in commits.
