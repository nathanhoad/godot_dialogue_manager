# Dialogue Response

A response on a [`DialogueLine`](./api-dialogueline.md).

## Properties

### id

```gdscript
var id: String
```

```csharp
public string Id
```

The ID of the response.

### next_id

```gdscript
var next_id: String
```

```csharp
public string NextId
```

The ID of the next line if this response is chosen.

### is_allowed

```gdscript
var is_allowed: bool
```

```csharp
public bool IsAllowed
```

Thether this line passed its condition check.

### condition_as_text

```gdscript
var condition_as_text: String
```

```csharp
public string ConditionAsText
```

The original condition (as a string) used to check if this response is allowed.

### text

```gdscript
var text: String
```

```csharp
public string Text
```

The text for this response.

### tags

```gdscript
var tags: PackedStringArray
```

```csharp
public Array<string> Tags
```

A list of tags.

### static_id

```gdscript
var static_id: String
```

```csharp
public string StaticId
```

The key used to translate the text (or the whole text again if no ID was specified on the response).

## Methods

### has_tag

```gdscript
func has_tag(tag_name: String) -> bool:
```

```csharp
public bool HasTag(string tagName)
```

Check if a dialogue line has a given tag.

### get_tag_value

```gdscript
func get_tag_value(tag_name: String) -> String:
```

```csharp
public string GetTagValue(string tagName)
```

Get the value of a tag if the tag is in the form of `tag=value`.
