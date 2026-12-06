# Getting Started with Dialogue Manager

## Installing

### Asset Store

The simplest way to install Dialogue Manager is through the Asset Store within Godot itself.

Once it's installed you can enabled it in your Project Settings.

### Download and copy

You can also download a copy from GitHub or Itch and copy the `addons/dialogue_manager` directory into your project.

Once it's copied in you might need to restart Godot a couple of times to make sure the `.godot` cache is up to date.

## Make a dialogue file

Navigate to the "Dialogue" tab in the editor.

![Dialogue tab](./files/dialogue-tab.png)

Start a new dialogue file by clicking the "Start a new file..." button.

![New and Open buttons](./files/new-open-buttons.png)

Choose where to save this new file.

Dialogue files start with a template (which you can change in [Project Settings](./settings.md#new-file-template)).

## Test it out

You can test simple dialogue with the test scene.

![Test button](./files/test-button.png)

## Opening it in game

There are a bunch of ways to show dialogue in your game. The simplest is by calling [`DialogueManager.show_dialogue_balloon`](./api-dialoguemanager.md#show_dialogue_balloon).

```gdscript
DialogueManager.show_dialogue_balloon(load("res://path/to/dialogue.dialogue"), "start")
```

```csharp
// Be sure to add "using DialogueManagerRuntime;"
DialogueManager.ShowDialogueBalloon(GD.Load<Resource>("res://path/to/dialogue.dialogue"), "start");
```