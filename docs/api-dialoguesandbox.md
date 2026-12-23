# DialogueSandbox

A `DialogueResource` contains the story. The host chooses the permissions for each invocation. You can play the same resource with different permissions at the same time. Passing no sandbox keeps the usual game state lookup and runtime hooks.

The [C# wrapper](./csharp.md#sandbox) forwards grants and requests to the same GDScript instance.

## Compile and run dialogue

```gdscript
var sandbox: DialogueSandbox = DialogueSandbox.new()
sandbox.allow_input("guest")
sandbox.allow_value("shop.price", 3)
sandbox.allow_value("coins", 10, true)

var source: String = """
using shop
~ start
set coins -= price
Guide: Welcome, {{guest}}. You have {{coins}} coins.
=> END
"""
var resource: DialogueResource = DialogueManager.create_resource_from_text(source, sandbox)
if resource == null:
    return
var states: Array = [{ guest = "Ada" }]
var line: DialogueLine = await resource.get_next_dialogue_line(
    "start", states, DMConstants.MutationBehaviour.Wait, sandbox
)
if line != null:
    print(line.text) # Welcome, Ada. You have 7 coins.
```

For third-party dialogue, read the source as text and pass it to `create_resource_from_text`. Sandboxed compilation records import names without reading the dependencies. Each jump resolves its target using the sandbox supplied for that call.

> [!IMPORTANT]
> The resource stores only content. Pass the sandbox on **every** line request, including response choices and jumps. Omitting it selects ordinary game state access.

With an existing resource, start directly from `get_next_dialogue_line`. Pass the same sandbox when advancing.

```gdscript
var first: DialogueLine = await resource.get_next_dialogue_line(
    "start", states, DMConstants.MutationBehaviour.Wait, sandbox
)
if first != null and first.responses.is_empty():
    var next_line: DialogueLine = await resource.get_next_dialogue_line(
        first.next_id, states, DMConstants.MutationBehaviour.Wait, sandbox
    )
```

## Choose what the story can use

A new sandbox has no bindings to the game. The current scene, autoloads, registered contexts, global classes, singletons, the dialogue resource and debugger state are absent. The usual dialogue syntax, arithmetic, conditions, random choices, waits and data constructors remain available. Data methods are explicitly listed in `DMDialogueAccess.DATA_METHODS`.

| Host API | What the dialogue gets |
| --- | --- |
| `allow_value(name, value, writable = false)` | A snapshot. Writable data persists across calls that share this sandbox. |
| `allow_input(name)` | A read-only snapshot of that top-level key from the first matching extra state dictionary, taken for each request. |
| `allow_property(name, getter, setter = Callable())` | A synchronous getter with no arguments. An optional synchronous setter receives one value. |
| `allow_function(name, handler)` | A named call with the handler's argument count. It can await a result. The handler stays in the host. |
| `allow_dependency(name, value)` | One exact dependency, described below. |

The methods return the sandbox for chaining. Use a plain name or one namespace and a member, such as `player.health`. A `using player` directive exposes just the registered members as short names. Duplicate or conflicting declarations are rejected. Create a separate sandbox for each independent set of writable values.

```gdscript
var player: Dictionary = { health = 10 }
sandbox.allow_property("player.health", func() -> int: return player.health,
    func(value: Variant) -> void:
        if value is int:
            player.health = clampi(value, 0, 100)
)
sandbox.allow_function("player.rest", func() -> void:
    player.health = 100
)
```

Dialogue can now read `{{player.health}}`, assign `set player.health = 8` or invoke `do player.rest()`. The dictionary that implements these operations stays private. Keep callbacks narrow. Validate argument types, ranges and game rules in the host before making changes.

Data includes null, booleans, numbers, strings, string names, vectors, colors, quaternions and arrays or dictionaries of data up to 32 levels deep. Dictionary keys must be scalar. The boundary checks nested values and rebuilds containers. Live objects, resources, callables, signals and RIDs cannot cross as data. Getter and function results are read-only snapshots. Arguments passed to the host are separate copies.

## Dependencies

```gdscript
var chapter: DialogueResource = DialogueManager.create_resource_from_text(
    "~ intro\nGuide: {{load(\"palette\").name}}\n=> END", sandbox
)
sandbox.allow_dependency("palette", { name = "Ruby" })
sandbox.allow_dependency("chapter", chapter)
var story: DialogueResource = DialogueManager.create_resource_from_text("""
import "chapter" as book
~ start
=>< book/intro
Guide: Back home.
""", sandbox)
```

- A `DialogueResource` supplies the cues for an exact import name. Precompiled jumps use its registered UID. In-memory dependencies get an ID local to the registry. The caller's permissions follow jumps, snippets, response targets and returns. Each transitive dependency needs its own grant.
- Plain data is available through `load("name")` and `Load("name")`. It is copied and read-only.
- Other resources are host assets. For example, register an audio stream under `welcome` and use `[#voice=welcome]`. Only the UI can obtain it through `line.get_tag_resource("voice")`.

Register dependencies before following a jump. An unavailable import ends that path and unrelated local cues remain playable. A different sandbox can supply that dependency to the same resource. A sandbox does no fallback path search and never consults the game's loader. The sandbox compiler uses local static IDs and skips project processing hooks.

## Rendering and restoring lines

Pass the sandbox as the final argument to `show_dialogue_balloon(resource, cue, states, sandbox)` or the other balloon helpers. A custom balloon must accept a fourth `start` argument and pass it along when fetching lines. The bundled example passes the selected sandbox on every line request. The manager rejects an incompatible balloon before attaching it to the scene.

Inline mutations keep the originating request's permissions, including during fast-forward. For a custom UI, use `line.format_bbcode(text)` immediately before displaying rich text and `line.get_tag_resource(name)` for assets. The bundled label preserves simple formatting such as bold, italic and hex colors and displays other BBCode literally. Godot's [BBCode reference](https://docs.godotengine.org/en/stable/tutorials/ui/bbcode_in_richtextlabel.html) describes which tags can read external resources.

```gdscript
var saved: String = line.to_serialized()
var restored: DialogueLine = await DialogueLine.new_from_serialized(saved, states, resource, sandbox)
```

Save data describes a position. The host supplies the story and permissions when restoring it. For untrusted saves, always pass the root resource and sandbox. Recreate any required state and bindings separately. The original loader-based restore API without a root remains available for trusted persisted resources.

## Rejections and limits

Connect `sandbox.denied(operation, member)` before adding grants. Invalid grants leave earlier bindings intact. A denied request stops its expression, so a refused argument cannot be forwarded to a callback. Each subsequent expression is resolved independently. Denied interpolations show `<null>`. Invalid source returns `null` and reports `compile` with a one-based line number.

`sandbox.max_steps` defaults to 128 automatic transitions per line request, including lookahead. Exceeding it ends that request. The budget does not bound parsing, memory, elapsed time or code inside callbacks. Put limits on source size and any expensive work in the host.

This boundary covers the dialogue language. Host GDScript, resource loading outside the dialogue runtime, mounted packs, native plugins, custom UI and game code responding to signals remain trusted. Load third-party stories as text. The legacy `validate_member_access` and `load_from_within_dialogue` hooks still customize ordinary dialogue. Use the explicit grants above when isolating a story.
