# Debugger

Dialogue Manager comes with a debugger for monitoring dialogue when running your game from the editor.

To view it, go to the Debugger tab and then the Dialogue tab within that.

![Debugger](./files/debugger.avif)

## State nodes

On the left side of the debugger panel, Dialogue Manager reports which nodes are currently known to dialogue.

The first item is what the "current scene" is.

The second list shows any [`DialogueContextNode`](./nodes-dialoguestatecontext.md)s that are in the scene tree.

And the last list shows any globals.

## History

The right side of the debugger panel shows the history of dialogue along with the dialogue file that it came from. Click the file name to open that dialogue file.