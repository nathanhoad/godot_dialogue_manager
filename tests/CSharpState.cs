using System.Threading.Tasks;
using Godot;
using DialogueManagerRuntime;

public partial class CSharpState : Node
{
  public const int SOME_CONSTANT = 2;

  public enum Things
  {
    FirstThing,
    SecondThing
  }

  [Export] public Things ThingsProperty = Things.FirstThing;

  [Export] public int SomeValue = 0;


  public async Task<Variant> GetAsyncValue()
  {
    await ToSignal(GetTree().CreateTimer(0.2f), Timer.SignalName.Timeout);
    return 100;
  }


  public async Task LongMutation()
  {
    await ToSignal(GetTree().CreateTimer(1.0f), Timer.SignalName.Timeout);
  }


  [Signal] public delegate void ThingHappenedEventHandler(string what);

  [Export] public string SkippableSteps = "";
  [Export] public int SkippedEventCount = 0;
  [Export] public int MutationsSkippedEventCount = 0;


  public override void _Ready()
  {
    DialogueManager.MutationsSkipped += () => MutationsSkippedEventCount += 1;
  }


  public async Task ShortSkippableMutation()
  {
    await ToSignal(GetTree(), SceneTree.SignalName.ProcessFrame);
    using var batch = DialogueManager.StartMutationBatch();
    batch.Skipped += () => SkippedEventCount += 1;
    await batch.WaitForSignal(this, SignalName.ThingHappened);
  }


  public async Task SkippableMutation()
  {
    using var batch = DialogueManager.StartMutationBatch();
    batch.Skipped += () => SkippedEventCount += 1;
    SkippableSteps = "started";
    if (await batch.WaitForSignal(this, SignalName.ThingHappened))
    {
      SkippableSteps += ",first";
    }
    if (await batch.WaitForSeconds(60))
    {
      SkippableSteps += ",second";
    }
    SkippableSteps += batch.IsSkipped ? ",skipped" : ",finished";
  }


  public int OverloadedMethod(int someNumber)
  {
    return someNumber * 2;
  }


  public string OverloadedMethod(string someString)
  {
    return someString + "!";
  }


  public string OverloadedMethod(Node someNode)
  {
    return "Node:" + someNode.Name;
  }


  public string OverloadedMethod(Node someNode, int count)
  {
    return "Node:" + someNode.Name + "x" + count;
  }
}
