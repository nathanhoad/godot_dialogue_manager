using System;
using System.Linq;
using System.Reflection;
using System.Threading.Tasks;
using Godot;
using Godot.Collections;

#nullable enable

namespace DialogueManagerRuntime
{

    public enum MutationBehaviour
    {
        Wait,
        DoNotWait,
        Skip
    }

    public enum TranslationSource
    {
        None,
        Guess,
        CSV,
        PO
    }

    public partial class DialogueManager : RefCounted
    {
        /// <summary>
        /// Handles the <see cref="DialogueStarted"/> event.
        /// </summary>
        /// <param name="dialogueResource">The dialogue resource that the balloon was started with.</param>
        public delegate void DialogueStartedEventHandler(Resource dialogueResource);

        /// <summary>
        /// Handles the <see cref="PassedCue"/> event.
        /// </summary>
        /// <param name="cue">The name of the cue that was passed.</param>
        public delegate void PassedCueEventHandler(string cue);

        /// <summary>
        /// Handles the <see cref="GotDialogue"/> event.
        /// </summary>
        /// <param name="dialogueLine">The line of dialogue that was found.</param>
        public delegate void GotDialogueEventHandler(DialogueLine dialogueLine);

        /// <summary>
        /// Handles the <see cref="WaitingForInput"/> event.
        /// </summary>
        public delegate void WaitingForInputEventHandler();

        /// <summary>
        /// Handles the <see cref="WaitedForInput"/> event.
        /// </summary>
        public delegate void WaitedForInputEventHandler();

        /// <summary>
        /// Handles the <see cref="SkippedWaitingForInput"/> event.
        /// </summary>
        public delegate void SkippedWaitingForInputEventHandler();

        /// <summary>
        /// Handles the <see cref="Mutated"/> event.
        /// </summary>
        /// <param name="mutation">The mutation that is about to run. Its <c>is_inline</c> value says whether
        /// it was written inline within a line of dialogue.</param>
        public delegate void MutatedEventHandler(Dictionary mutation);

        /// <summary>
        /// Handles the <see cref="MutationsSkipped"/> event.
        /// </summary>
        public delegate void MutationsSkippedEventHandler();

        /// <summary>
        /// Handles the <see cref="DialogueEnded"/> event.
        /// </summary>
        /// <param name="dialogueResource">The dialogue resource that the ended dialogue was requested from.</param>
        public delegate void DialogueEndedEventHandler(Resource dialogueResource);

        /// <summary>
        /// Emitted when a dialogue balloon is created and dialogue starts.
        /// </summary>
        public static event DialogueStartedEventHandler? DialogueStarted;

        /// <summary>
        /// Emitted when a cue is encountered while traversing dialogue, usually when jumping from a goto line.
        /// </summary>
        public static event PassedCueEventHandler? PassedCue;

        /// <summary>
        /// Emitted when a line of dialogue is encountered.
        /// </summary>
        public static event GotDialogueEventHandler? GotDialogue;

        /// <summary>
        /// Emitted when a mutation is encountered.
        /// </summary>
        public static event MutatedEventHandler? Mutated;

        /// <summary>
        /// Emitted when <see cref="SkipMutations"/> is called, before the dialogue stops waiting for any running mutations.
        /// This is emitted for every skip, whether or not anything was running.
        /// </summary>
        public static event MutationsSkippedEventHandler? MutationsSkipped;

        /// <summary>
        /// Emitted when waiting for input.
        /// </summary>
        public static event WaitingForInputEventHandler? WaitingForInput;

        /// <summary>
        /// Emitted when waiting for input received input. This is not emitted if the wait is skipped by
        /// <see cref="SkipMutations"/> (listen for <see cref="SkippedWaitingForInput"/> instead).
        /// </summary>
        public static event WaitedForInputEventHandler? WaitedForInput;

        /// <summary>
        /// Emitted when something that was waiting for input stops waiting without receiving any input (eg. the
        /// wait was skipped by <see cref="SkipMutations"/>). Every <see cref="WaitingForInput"/> is followed by
        /// either this or <see cref="WaitedForInput"/>.
        /// </summary>
        public static event SkippedWaitingForInputEventHandler? SkippedWaitingForInput;

        /// <summary>
        /// Emitted when some dialogue has reached the end.
        /// </summary>
        public static event DialogueEndedEventHandler? DialogueEnded;

        /// <summary>
        /// Used internally. Emitted when a C# method called from dialogue has finished.
        /// </summary>
        /// <param name="id">The ID of the call that this is the result for.</param>
        /// <param name="value">The value that the method returned, if any.</param>
        [Signal] public delegate void ResolvedEventHandler(double id, Variant value);

        private static readonly Random random = new();

        private static readonly System.Collections.Generic.Dictionary<int, TaskCompletionSource<RefCounted?>> getNextLineRequests = [];
        private static readonly System.Collections.Generic.Dictionary<int, TaskCompletionSource<RefCounted?>> getLineRequests = [];
        private static readonly System.Collections.Generic.Dictionary<int, TaskCompletionSource<bool>> mutateRequests = [];

        private static Type[]? cachedAssemblyTypes;
        private static Type[] AssemblyTypes => cachedAssemblyTypes ??= Assembly.GetExecutingAssembly().GetTypes();

        private static readonly System.Collections.Generic.Dictionary<Type, MethodInfo[]> MethodCache = [];
        private static MethodInfo[] GetMethodsForType(Type type)
        {
            if (!MethodCache.TryGetValue(type, out var methods))
            {
                methods = type.GetMethods(BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public | BindingFlags.FlattenHierarchy);
                MethodCache[type] = methods;
            }
            return methods;
        }

        private static void OnBridgeGetNextDialogueLineCompleted(int callId, RefCounted? line)
        {
            if (getNextLineRequests.Remove(callId, out var tcs))
            {
                tcs.SetResult(line);
            }
        }

        private static void OnBridgeGetLineCompleted(int callId, RefCounted? line)
        {
            if (getLineRequests.Remove(callId, out var tcs))
            {
                tcs.SetResult(line);
            }
        }

        private static void OnBridgeMutated(int callId)
        {
            if (mutateRequests.Remove(callId, out var tcs))
            {
                tcs.SetResult(true);
            }
        }

        private static GodotObject? instance;
        public static GodotObject Instance => instance ??= InitializeInstance();

        private static GodotObject InitializeInstance()
        {
            var dm = Engine.GetSingleton("DialogueManager");
            dm.Connect("dialogue_started", Callable.From((Resource dialogueResource) => DialogueStarted?.Invoke(dialogueResource)));
            dm.Connect("passed_cue", Callable.From((string cue) => PassedCue?.Invoke(cue)));
            dm.Connect("got_dialogue", Callable.From((RefCounted line) => GotDialogue?.Invoke(new DialogueLine(line))));
            dm.Connect("mutated", Callable.From((Dictionary mutation) => Mutated?.Invoke(mutation)));
            dm.Connect("mutations_skipped", Callable.From(() => MutationsSkipped?.Invoke()));
            dm.Connect("waiting_for_input", Callable.From(() => WaitingForInput?.Invoke()));
            dm.Connect("waited_for_input", Callable.From(() => WaitedForInput?.Invoke()));
            dm.Connect("skipped_waiting_for_input", Callable.From(() => SkippedWaitingForInput?.Invoke()));
            dm.Connect("dialogue_ended", Callable.From((Resource dialogueResource) => DialogueEnded?.Invoke(dialogueResource)));

            dm.Connect("bridge_get_next_dialogue_line_completed", Callable.From((int callId, RefCounted? line) => OnBridgeGetNextDialogueLineCompleted(callId, line)));
            dm.Connect("bridge_get_line_completed", Callable.From((int callId, RefCounted? line) => OnBridgeGetLineCompleted(callId, line)));
            dm.Connect("bridge_mutated", Callable.From((int callId) => OnBridgeMutated(callId)));

            return dm;
        }

        /// <summary>
        /// The list of globals that dialogue can query.
        /// </summary>
        public static Godot.Collections.Array GameStates
        {
            get => (Godot.Collections.Array)Instance.Get("game_states");
            set => Instance.Set("game_states", value);
        }

        /// <summary>
        /// Allow dialogue to call singletons.
        /// </summary>
        public static bool IncludeSingletons
        {
            get => (bool)Instance.Get("include_singletons");
            set => Instance.Set("include_singletons", value);
        }

        /// <summary>
        /// Allow dialogue to call static methods/properties on classes
        /// </summary>
        public static bool IncludeClasses
        {
            get => (bool)Instance.Get("include_classes");
            set => Instance.Set("include_classes", value);
        }


        /// <summary>
        /// Allow dialogue to call methods on the dialogue resource.
        /// </summary>
        public static bool IncludeDialogueResourceAsSelf
        {
            get => (bool)Instance.Get("include_dialogue_resource_as_self");
            set => Instance.Set("include_dialogue_resource_as_self", value);
        }

        /// <summary>
        /// A runtime override for the project setting to ignore missing state values.
        /// </summary>
        public static bool IgnoreMissingStateValues
        {
            get => (bool)Instance.Get("ignore_missing_state_values");
            set => Instance.Set("ignore_missing_state_values", value);
        }

        /// <summary>
        /// Used to resolve the current scene. Override if your game manages the current scene itself.
        /// </summary>
        public static Func<Node> GetCurrentScene
        {
            set => Instance.Set("get_current_scene", Callable.From(value));
        }

        /// <summary>
        /// Used to resolve the load function used in <c>*.dialogue</c> files. Override this if you need safer loading or custom loading logic.
        /// </summary>
        public static Func<string, GodotObject> LoadFromWithinDialogue = GD.Load;

        /// <summary>
        /// Set a filter hook for member access on GodotObject things. The delegate is
        /// stored on the GDScript-side <c>validate_member_access</c> Callable property
        /// and is invoked whenever a thing's property, method, or string-keyed index is
        /// about to be accessed at runtime. Return <c>""</c> to allow, or a non-empty
        /// error string to deny.
        /// <paramref name="kind"/> is one of: "property", "property_set", "method", "index".
        /// </summary>
        public static Func<Variant, StringName, StringName, string> ValidateMemberAccess
        {
            set => Instance.Set("validate_member_access", Callable.From(value));
        }

        /// <summary>
        /// Set a random seed.
        /// </summary>
        /// <param name="nextSeed"></param>
        public static void ReseedRandomizer(int nextSeed)
        {
            Instance.Call("reseed_randomizer", nextSeed);
        }


        /// <summary>
        /// Step through lines and run any mutations until we either hit some dialogue or the end of the conversation.
        /// </summary>
        /// <param name="dialogueResource"></param>
        /// <param name="key"></param>
        /// <param name="extraGameStates">Array of extra nodes to expose as state to the dialogue</param>
        /// <param name="mutation_behaviour"></param>
        /// <returns>The next dialogue line</returns>
        public static async Task<DialogueLine?> GetNextDialogueLine(Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null, MutationBehaviour mutation_behaviour = MutationBehaviour.Wait)
        {
            int id = random.Next();
            var tcs = new TaskCompletionSource<RefCounted?>();
            getNextLineRequests[id] = tcs;

            Instance.Call("_bridge_get_next_dialogue_line", id, dialogueResource, key, extraGameStates ?? [], (int)mutation_behaviour);

            var line = await tcs.Task;
            return line == null ? null : new DialogueLine(line);
        }


        /// <summary>
        /// Get a line by its ID
        /// </summary>
        /// <param name="dialogueResource"></param>
        /// <param name="key"></param>
        /// <param name="extraGameStates">Array of extra nodes to expose as state to the dialogue</param>
        /// <returns></returns>
        public static async Task<DialogueLine?> GetLine(Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
        {
            int id = random.Next();
            var tcs = new TaskCompletionSource<RefCounted?>();
            getLineRequests[id] = tcs;

            Instance.Call("_bridge_get_line", id, dialogueResource, key, extraGameStates ?? []);

            var line = await tcs.Task;
            return line == null ? null : new DialogueLine(line);
        }


        /// <summary>
        /// Generate a dialogue resource on the fly from some text
        /// </summary>
        /// <param name="text"></param>
        /// <param name="sandboxStates">If given, the dialogue can only use these states.</param>
        /// <returns></returns>
        public static Resource CreateResourceFromText(string text, Godot.Collections.Array sandboxStates = null)
        {
            return (Resource)(GodotObject)Instance.Call("create_resource_from_text", text, sandboxStates == null ? new Variant() : sandboxStates);
        }



        /// <summary>
        /// Set the default balloon to use at runtime.
        /// </summary>
        /// <param name="balloonScene"></param>
        /// <returns></returns>
        public static Error SetDefaultBalloon(Variant balloonScene)
        {
            return (Error)(int)Instance.Call("set_default_balloon", balloonScene);
        }


        /// <summary>
        /// Show the example balloon
        /// </summary>
        /// <param name="dialogueResource"></param>
        /// <param name="key"></param>
        /// <param name="extraGameStates"></param>
        /// <returns></returns>
        public static CanvasLayer ShowExampleDialogueBalloon(Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
        {
            return (CanvasLayer)(GodotObject)Instance.Call("show_example_dialogue_balloon", dialogueResource, key, extraGameStates ?? new Array<Variant>());
        }


        /// <summary>
        /// Show the configured dialogue balloon
        /// </summary>
        /// <param name="dialogueResource"></param>
        /// <param name="key"></param>
        /// <param name="extraGameStates"></param>
        /// <returns></returns>
        public static Node ShowDialogueBalloon(Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
        {
            return (Node)(GodotObject)Instance.Call("show_dialogue_balloon", dialogueResource, key, extraGameStates ?? new Array<Variant>());
        }


        /// <summary>
        /// Show a given balloon scene
        /// </summary>
        /// <param name="balloonScene"></param>
        /// <param name="dialogueResource"></param>
        /// <param name="key"></param>
        /// <param name="extraGameStates"></param>
        /// <returns></returns>
        public static Node ShowDialogueBalloonScene(string balloonScene, Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
        {
            return (Node)(GodotObject)Instance.Call("show_dialogue_balloon_scene", balloonScene, dialogueResource, key, extraGameStates ?? new Array<Variant>());
        }

        /// <summary>
        /// Show a given balloon scene
        /// </summary>
        /// <param name="balloonScene"></param>
        /// <param name="dialogueResource"></param>
        /// <param name="key"></param>
        /// <param name="extraGameStates"></param>
        /// <returns></returns>
        public static Node ShowDialogueBalloonScene(PackedScene balloonScene, Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
        {
            return (Node)(GodotObject)Instance.Call("show_dialogue_balloon_scene", balloonScene, dialogueResource, key, extraGameStates ?? new Array<Variant>());
        }

        /// <summary>
        /// Show a given balloon scene
        /// </summary>
        /// <param name="balloonScene"></param>
        /// <param name="dialogueResource"></param>
        /// <param name="key"></param>
        /// <param name="extraGameStates"></param>
        /// <returns></returns>
        public static Node ShowDialogueBalloonScene(Node balloonScene, Resource dialogueResource, string key = "", Array<Variant>? extraGameStates = null)
        {
            return (Node)(GodotObject)Instance.Call("show_dialogue_balloon_scene", balloonScene, dialogueResource, key, extraGameStates ?? new Array<Variant>());
        }


        /// <summary>
        /// Resolve a static line ID to an actual line ID
        /// </summary>
        /// <param name="dialogueResource"></param>
        /// <param name="staticId"></param>
        /// <returns></returns>
        public static string StaticIdToLineId(Resource dialogueResource, string staticId)
        {
            return (string)Instance.Call("static_id_to_line_id", dialogueResource, staticId);
        }


        /// <summary>
        /// Resolve a static line ID to any actual line IDs that match
        /// </summary>
        /// <param name="dialogueResource"></param>
        /// <param name="staticId"></param>
        /// <returns></returns>
        public static Array<string> StaticIdToLineIds(Resource dialogueResource, string staticId)
        {
            return (Array<string>)Instance.Call("static_id_to_line_ids", dialogueResource, staticId);
        }


        public static async Task Mutate(Dictionary mutation, Array<Variant>? extraGameStates = null, bool isInlineMutation = false)
        {
            int id = random.Next();
            var tcs = new TaskCompletionSource<bool>();
            mutateRequests[id] = tcs;

            Instance.Call("_bridge_mutate", id, mutation, extraGameStates ?? new Array<Variant>(), isInlineMutation);

            await tcs.Task;
        }


        /// <summary>
        /// Stop waiting for any mutations that are currently running. Mutation methods that wait for
        /// things using <see cref="StartMutationBatch"/> will run straight through to their end. This applies
        /// to every dialogue that is running at the time, not just one of them.
        /// </summary>
        public static void SkipMutations()
        {
            Instance.Call("skip_mutations");
        }


        /// <summary>
        /// Start a batch of things to wait for that will be skipped by <see cref="SkipMutations"/>. Declare
        /// it with <c>using</c> so that it stops listening for skips when the mutation method ends.
        /// </summary>
        public static DMMutationBatch StartMutationBatch()
        {
            return new DMMutationBatch();
        }


        public static Array<Dictionary> GetMembersForScript(Script script)
        {
            string typeName = script.ResourcePath.GetFile().GetBaseName();
            var matchingType = AssemblyTypes.FirstOrDefault(t => t.Name == typeName);

            if (matchingType == null) return [];

            return GetMembersForType(matchingType);
        }


        public static Array<Dictionary> GetMembersForPropertyChain(Script script, Array<string> chain)
        {
            string typeName = script.ResourcePath.GetFile().GetBaseName();
            var currentType = AssemblyTypes.FirstOrDefault(t => t.Name == typeName);

            if (currentType == null) return [];

            foreach (var segment in chain)
            {
                currentType = ResolvePropertyType(currentType, segment);
                if (currentType == null) return [];
            }

            return GetMembersForType(currentType);
        }


        public static Dictionary GetMethodInfoForPropertyChain(Script script, Array<string> chain, string methodName)
        {
            string typeName = script.ResourcePath.GetFile().GetBaseName();
            var currentType = AssemblyTypes.FirstOrDefault(t => t.Name == typeName);

            if (currentType == null) return [];

            foreach (var segment in chain)
            {
                currentType = ResolvePropertyType(currentType, segment);
                if (currentType == null) return [];
            }

            var methodInfo = currentType
                .GetMethods(BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public)
                .FirstOrDefault(m => m.Name == methodName && !m.IsSpecialName);
            if (methodInfo == null) return [];

            return BuildMethodDictionary(methodInfo);
        }


        private static Array<Dictionary> GetMembersForType(Type type)
        {
            Array<Dictionary> members = [];

            if (type.IsEnum)
            {
                foreach (var name in type.GetEnumNames())
                {
                    members.Add(new Dictionary() {
                        { "name", name },
                        { "type", "enum" }
                    });
                }
                return members;
            }

            var memberInfos = type.GetMembers(BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public);
            foreach (var memberInfo in memberInfos)
            {
                switch (memberInfo.MemberType)
                {
                    case MemberTypes.Field:
                        FieldInfo fieldInfo = (FieldInfo)memberInfo;
                        string fieldType;
                        if (fieldInfo.FieldType.ToString().Contains("EventHandler"))
                        {
                            fieldType = "signal";
                        }
                        else if (fieldInfo.IsLiteral)
                        {
                            fieldType = "constant";
                        }
                        else
                        {
                            fieldType = "property";
                        }
                        members.Add(new Dictionary() {
                            { "name", memberInfo.Name },
                            { "type", fieldType },
                            { "class_name", GetFriendlyTypeName(fieldInfo.FieldType) }
                        });
                        break;

                    case MemberTypes.Property:
                        PropertyInfo propInfo = (PropertyInfo)memberInfo;
                        members.Add(new Dictionary() {
                            { "name", memberInfo.Name },
                            { "type", "property" },
                            { "class_name", GetFriendlyTypeName(propInfo.PropertyType) }
                        });
                        break;

                    case MemberTypes.Method:
                        MethodInfo methodInfo = (MethodInfo)memberInfo;
                        if (methodInfo.IsSpecialName) continue;
                        members.Add(BuildMethodDictionary(methodInfo));
                        break;

                    case MemberTypes.NestedType:
                        members.Add(new Dictionary() {
                            { "name", memberInfo.Name },
                            { "type", "constant" }
                        });
                        break;

                    default:
                        continue;
                }
            }

            return members;
        }


        private static Dictionary BuildMethodDictionary(MethodInfo methodInfo)
        {
            var args = new Array<Dictionary>();
            foreach (var param in methodInfo.GetParameters())
            {
                args.Add(new Dictionary() {
                    { "name", param.Name ?? "" },
                    { "type", (int)Variant.Type.Nil },
                    { "class_name", GetFriendlyTypeName(param.ParameterType) }
                });
            }
            return new Dictionary() {
                { "name", methodInfo.Name },
                { "type", "method" },
                { "args", args }
            };
        }


        private static Type? ResolvePropertyType(Type type, string memberName)
        {
            var field = type.GetField(memberName, BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public);
            if (field != null) return field.FieldType;

            var prop = type.GetProperty(memberName, BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public);
            if (prop != null) return prop.PropertyType;

            var nested = type.GetNestedType(memberName, BindingFlags.Public);
            if (nested != null) return nested;

            return null;
        }


        private static string GetFriendlyTypeName(Type type)
        {
            if (type == typeof(int)) return "int";
            if (type == typeof(long)) return "long";
            if (type == typeof(float)) return "float";
            if (type == typeof(double)) return "double";
            if (type == typeof(bool)) return "bool";
            if (type == typeof(string)) return "string";
            if (type == typeof(void)) return "void";
            if (type == typeof(byte)) return "byte";
            if (type == typeof(short)) return "short";
            if (type == typeof(char)) return "char";
            if (type == typeof(decimal)) return "decimal";
            return type.Name;
        }


        private static readonly System.Collections.Generic.Dictionary<string, Type?> ScriptTypeCache = [];

        // Instances can just be asked for their type but when dialogue refers to a class by name we are handed the script itself so we need to find the 
        // type that script defines in order to reflect on its static members.
        private static Type? GetTypeForThing(GodotObject thing)
        {
            if (thing is DotnetTypeReference typeReference) return typeReference.Type;
            if (thing is not Script script) return thing.GetType();

            string path = script.ResourcePath;
            if (ScriptTypeCache.TryGetValue(path, out Type? cachedType)) return cachedType;

            // A type can have more than one script path.
            Type? type = AppDomain.CurrentDomain.GetAssemblies()
                .Where(assembly => assembly.IsDefined(typeof(AssemblyHasScriptsAttribute), false))
                .SelectMany(assembly => assembly.GetTypes())
                .FirstOrDefault(t => t.GetCustomAttributes<ScriptPathAttribute>(false).Any(attribute => attribute.Path == path));

            // Godot requires that a script's class name matches its file name so fall back to that if the attribute lookup fails.
            type ??= AssemblyTypes.FirstOrDefault(t => t.Name == path.GetFile().GetBaseName());

            ScriptTypeCache[path] = type;
            return type;
        }


        // Find the public members of a type by name, including any static members that are declared on its base classes.
        private static MemberInfo[] GetPublicMembers(Type type, string name)
        {
            var memberInfos = type.GetMember(name, BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public | BindingFlags.FlattenHierarchy);
            if (memberInfos.Length > 0) return memberInfos;

            // Nested types (eg. enums) aren't included when flattening the hierarchy.
            for (Type? baseType = type.BaseType; baseType != null; baseType = baseType.BaseType)
            {
                Type? nestedType = baseType.GetNestedType(name, BindingFlags.Public);
                if (nestedType != null) return [nestedType];
            }

            return memberInfos;
        }


        // Classes referenced by name (and nested types) have no instance to work with so only their static members are available.
        private static bool IsStaticOnly(GodotObject thing)
        {
            return thing is Script || thing is DotnetTypeReference;
        }


        private static bool IsStaticMember(MemberInfo memberInfo)
        {
            return memberInfo switch
            {
                FieldInfo fieldInfo => fieldInfo.IsStatic,
                PropertyInfo propInfo => (propInfo.GetMethod ?? propInfo.SetMethod)?.IsStatic ?? false,
                MethodInfo methodInfo => methodInfo.IsStatic,
                _ => true
            };
        }


        public static bool ThingHasConstant(GodotObject thing, string property)
        {
            Type? type = GetTypeForThing(thing);
            if (type == null) return false;

            var memberInfos = GetPublicMembers(type, property);
            return memberInfos.Length > 0;
        }


        public Variant ResolveThingConstant(GodotObject thing, string property)
        {
            Type? type = GetTypeForThing(thing) ?? throw new Exception($"{thing} is not a C# object or class.");

            // A class referenced by name has no instance to read from so only its static members are available.
            GodotObject? target = IsStaticOnly(thing) ? null : thing;

            var memberInfos = GetPublicMembers(type, property);
            foreach (var memberInfo in memberInfos)
            {
                if (memberInfo == null) continue;

                bool isStatic = IsStaticMember(memberInfo);
                if (target == null && !isStatic)
                {
                    throw new Exception($"{property} is not static so it can't be accessed by class name on {type.Name}.");
                }

                try
                {
                    switch (memberInfo)
                    {
                        case FieldInfo fieldInfo:
                            return ConvertValueToVariant(fieldInfo.GetValue(isStatic ? null : target));

                        case PropertyInfo propInfo:
                            return ConvertValueToVariant(propInfo.GetValue(isStatic ? null : target));

                        case Type nestedType when nestedType.IsEnum:
                            return GetEnumAsDictionary(nestedType);

                        // Any other nested type is handed back as a reference so that its static members can be resolved in turn.
                        case Type nestedType:
                            return DotnetTypeReference.For(nestedType);

                        default:
                            break;
                    }
                }
                catch (Exception e)
                {
                    throw new Exception($"{property} is not supported by Variant.", e);
                }
            }

            throw new Exception($"{property} is not a public constant on {thing}");
        }


        public static bool SetThingConstant(GodotObject thing, string property, Variant value)
        {
            Type? type = GetTypeForThing(thing);

            if (type == null) return false;

            // A class referenced by name has no instance to write to so only its static members are available.
            GodotObject? target = IsStaticOnly(thing) ? null : thing;

            var memberInfos = GetPublicMembers(type, property);
            foreach (var memberInfo in memberInfos)
            {
                if (memberInfo == null) continue;

                bool isStatic = IsStaticMember(memberInfo);
                if (target == null && !isStatic)
                {
                    throw new Exception($"{property} is not static so it can't be assigned by class name on {type.Name}.");
                }

                switch (memberInfo)
                {
                    case FieldInfo fieldInfo:
                        if (fieldInfo.IsLiteral || fieldInfo.IsInitOnly)
                        {
                            throw new Exception($"{property} is read-only on {type.Name}.");
                        }
                        fieldInfo.SetValue(isStatic ? null : target, ConvertVariantToValue(value, fieldInfo.FieldType));
                        return true;

                    case PropertyInfo propInfo:
                        if (!propInfo.CanWrite)
                        {
                            throw new Exception($"{property} is read-only on {type.Name}.");
                        }
                        propInfo.SetValue(isStatic ? null : target, ConvertVariantToValue(value, propInfo.PropertyType));
                        return true;

                    default:
                        break;
                }
            }

            return false;
        }


        Dictionary GetEnumAsDictionary(Type enumType)
        {
            Dictionary dictionary = [];
            foreach (var value in enumType.GetEnumValuesAsUnderlyingType())
            {
                var key = enumType.GetEnumName(value);
                if (key != null)
                {
                    dictionary.Add(key, ConvertValueToVariant(value));
                }
            }
            return dictionary;
        }


        // The reverse of ConvertValueToVariant (unbox a Variant into something that can be assigned to a member of the given type).
        private static object? ConvertVariantToValue(Variant value, Type targetType)
        {
            object? raw = value.Obj;

            if (raw == null) return null;

            Type type = Nullable.GetUnderlyingType(targetType) ?? targetType;

            if (type.IsInstanceOfType(raw)) return raw;
            if (type.IsEnum) return Enum.ToObject(type, Convert.ChangeType(raw, Enum.GetUnderlyingType(type)));
            if (type.IsPrimitive || type == typeof(string) || type == typeof(decimal)) return Convert.ChangeType(raw, type);

            // Anything else (typed collections, StringName, etc) goes through the generic marshaller.
            try
            {
                MethodInfo asMethod = typeof(Variant)
                    .GetMethods(BindingFlags.Public | BindingFlags.Instance)
                    .First(m => m.Name == nameof(Variant.As) && m.IsGenericMethodDefinition)
                    .MakeGenericMethod(type);
                return asMethod.Invoke(value, null);
            }
            catch (Exception)
            {
                return raw;
            }
        }


        Variant ConvertValueToVariant(object? value)
        {
            if (value == null) return default;

            Type rawType = value.GetType();
            if (rawType.IsEnum)
            {
                value = Convert.ChangeType(value, Enum.GetUnderlyingType(rawType));
            }

            return value switch
            {
                Variant v => v,
                bool v => Variant.From(v),
                byte v => Variant.From((long)v),
                sbyte v => Variant.From((long)v),
                short v => Variant.From((long)v),
                ushort v => Variant.From((long)v),
                int v => Variant.From((long)v),
                uint v => Variant.From((long)v),
                long v => Variant.From(v),
                ulong v => Variant.From((long)v),
                float v => Variant.From((double)v),
                double v => Variant.From(v),
                string v => Variant.From(v),
                Godot.Collections.Array v => v,
                Godot.Collections.Dictionary v => v,
                GodotObject godotObj => Variant.From(godotObj),
                _ => ConvertOtherValueToVariant(value, rawType)
            };
        }


        // Anything Variant supports that isn't covered by the fast paths above (typed collections like Array<T> and Dictionary<TKey, TValue>, packed arrays,
        // Vector2/3/4, Color, etc) is boxed through the generic marshaller so it survives the trip into GDScript instead of silently becoming null.
        Variant ConvertOtherValueToVariant(object value, Type rawType)
        {
            try
            {
                MethodInfo from = typeof(Variant)
                    .GetMethods(BindingFlags.Public | BindingFlags.Static)
                    .First(m => m.Name == nameof(Variant.From) && m.IsGenericMethodDefinition)
                    .MakeGenericMethod(rawType);
                return (Variant)from.Invoke(null, [value])!;
            }
            catch (Exception)
            {
                return default;
            }
        }


        // Find the overload of a method that best fits the given args (taking inheritance into account) and describe it in the same shape 
        // as Object.get_method_list(). If no overload is compatible then just use the first method with that name.
        public static Dictionary GetMethodInfo(GodotObject thing, string method, Array<Variant> args)
        {
            if (thing == null) return [];

            MethodInfo? methodInfo = GetMethodInfoFor(thing, method, args) ?? GetMethodsForThing(thing).FirstOrDefault(m => m.Name == method && !m.IsSpecialName);

            if (methodInfo == null) return [];

            var dictionary = new Dictionary
            {
                ["name"] = methodInfo.Name,
                ["flags"] = 0,
                ["dotnet"] = true
            };

            var argsList = new Array<Dictionary>();
            foreach (ParameterInfo parameter in methodInfo.GetParameters())
            {
                var paramInfo = new Dictionary();
                Variant.Type godotType = ConvertToVariantType(parameter.ParameterType);

                paramInfo["name"] = parameter.Name ?? "";
                paramInfo["type"] = (int)godotType;
                paramInfo["class_name"] = godotType == Variant.Type.Object ? parameter.ParameterType.Name : string.Empty;
                paramInfo["hint_string"] = string.Empty;

                argsList.Add(paramInfo);
            }

            dictionary["args"] = argsList;
            return dictionary;
        }


        private static Variant.Type ConvertToVariantType(Type type)
        {
            if (type == typeof(void)) return Variant.Type.Nil;
            if (type == typeof(bool)) return Variant.Type.Bool;
            if (type == typeof(long) || type == typeof(int) || type == typeof(short) || type == typeof(byte)) return Variant.Type.Int;
            if (type == typeof(double) || type == typeof(float)) return Variant.Type.Float;
            if (type == typeof(string)) return Variant.Type.String;

            if (type == typeof(Vector2)) return Variant.Type.Vector2;
            if (type == typeof(Vector2I)) return Variant.Type.Vector2I;
            if (type == typeof(Rect2)) return Variant.Type.Rect2;
            if (type == typeof(Rect2I)) return Variant.Type.Rect2I;
            if (type == typeof(Vector3)) return Variant.Type.Vector3;
            if (type == typeof(Vector3I)) return Variant.Type.Vector3I;
            if (type == typeof(Transform2D)) return Variant.Type.Transform2D;
            if (type == typeof(Vector4)) return Variant.Type.Vector4;
            if (type == typeof(Vector4I)) return Variant.Type.Vector4I;
            if (type == typeof(Plane)) return Variant.Type.Plane;
            if (type == typeof(Quaternion)) return Variant.Type.Quaternion;
            if (type == typeof(Aabb)) return Variant.Type.Aabb;
            if (type == typeof(Basis)) return Variant.Type.Basis;
            if (type == typeof(Transform3D)) return Variant.Type.Transform3D;
            if (type == typeof(Projection)) return Variant.Type.Projection;

            if (type == typeof(Color)) return Variant.Type.Color;
            if (type == typeof(StringName)) return Variant.Type.StringName;
            if (type == typeof(NodePath)) return Variant.Type.NodePath;
            if (type == typeof(Rid)) return Variant.Type.Rid;

            if (typeof(GodotObject).IsAssignableFrom(type)) return Variant.Type.Object;
            if (typeof(Dictionary).IsAssignableFrom(type)) return Variant.Type.Dictionary;
            if (typeof(Godot.Collections.Array).IsAssignableFrom(type)) return Variant.Type.Array;

            if (type == typeof(byte[])) return Variant.Type.PackedByteArray;
            if (type == typeof(int[])) return Variant.Type.PackedInt32Array;
            if (type == typeof(long[])) return Variant.Type.PackedInt64Array;
            if (type == typeof(float[])) return Variant.Type.PackedFloat32Array;
            if (type == typeof(double[])) return Variant.Type.PackedFloat64Array;
            if (type == typeof(string[])) return Variant.Type.PackedStringArray;
            if (type == typeof(Vector2[])) return Variant.Type.PackedVector2Array;
            if (type == typeof(Vector3[])) return Variant.Type.PackedVector3Array;
            if (type == typeof(Color[])) return Variant.Type.PackedColorArray;
            if (type == typeof(Vector4[])) return Variant.Type.PackedVector4Array;

            return Variant.Type.Nil;
        }

        private static bool IsCompatible(Type expectedType, Type providedType)
        {
            if (expectedType.IsAssignableFrom(providedType)) return true;

            Variant.Type expectedVariant = ConvertToVariantType(expectedType);
            Variant.Type actualVariant = ConvertToVariantType(providedType);

            return expectedVariant == actualVariant && expectedVariant != Variant.Type.Nil;
        }



        public static bool ThingHasMethod(GodotObject thing, string method, Array<Variant> args)
        {
            return GetMethodInfoFor(thing, method, args) != null;
        }


        public async void ResolveThingMethod(float id, GodotObject thing, string method, Array<Variant> args)
        {
            // Add a single frame wait in case the method returns before signals can listen
            await ToSignal(Engine.GetMainLoop(), SceneTree.SignalName.ProcessFrame);

            var methodInfo = GetMethodInfoFor(thing, method, args);

            if (methodInfo == null)
            {
                EmitSignal(SignalName.Resolved, id, default);
                return;
            }

#nullable disable
            // Convert the method args to something reflection can handle
            ParameterInfo[] argTypes = methodInfo.GetParameters();
            object[] _args = new object[argTypes.Length];
            for (int i = 0; i < argTypes.Length; i++)
            {
                // check if args is assignable from derived type
                if (i < args.Count && args[i].Obj != null)
                {
                    if (argTypes[i].ParameterType.IsAssignableFrom(args[i].Obj.GetType()))
                    {
                        _args[i] = args[i].Obj;
                    }
                    // fallback to assigning primitive types
                    else
                    {
                        _args[i] = Convert.ChangeType(args[i].Obj, argTypes[i].ParameterType);
                    }
                }
                else if (argTypes[i].DefaultValue != null)
                {
                    _args[i] = argTypes[i].DefaultValue;
                }
            }

            // invoke method and handle the result based on return type
            object result = methodInfo.Invoke(methodInfo.IsStatic ? null : thing, _args);

            if (result is Task taskResult)
            {
                await taskResult;
                try
                {
                    object value = taskResult.GetType().GetProperty("Result").GetValue(taskResult);
                    EmitSignal(SignalName.Resolved, id, ConvertValueToVariant(value));
                }
                catch (Exception)
                {
                    EmitSignal(SignalName.Resolved, id, default);
                }
            }
            else
            {
                EmitSignal(SignalName.Resolved, id, ConvertValueToVariant(result));
            }
        }
#nullable enable


        // Get the methods that can be called on a thing. A nested type reference has no instance so only its static methods are callable.
        private static System.Collections.Generic.IEnumerable<MethodInfo> GetMethodsForThing(GodotObject thing)
        {
            if (thing is DotnetTypeReference typeReference)
            {
                return GetMethodsForType(typeReference.Type).Where(m => m.IsStatic);
            }

            return GetMethodsForType(thing.GetType());
        }


        private static MethodInfo? GetMethodInfoFor(GodotObject thing, string method, Array<Variant> args)
        {
            return GetMethodsForThing(thing).Where(m => m.Name == method).FirstOrDefault(m =>
            {
                ParameterInfo[] parameters = m.GetParameters();

                if (args.Count > parameters.Length) return false;

                for (int i = args.Count; i < parameters.Length; i++)
                {
                    if (!parameters[i].IsOptional) return false;
                }

                Type[] argTypes = [.. args.Select(arg =>
                {
                    // If the item is boxed inside a Godot Variant, extract its actual type.
                    if (arg is Variant godotVariant)
                    {
                        return godotVariant.VariantType switch
                        {
                            Variant.Type.Nil => typeof(object),
                            Variant.Type.Bool => typeof(bool),
                            Variant.Type.Int => typeof(long), // Godot ints map to C# longs
                            Variant.Type.Float => typeof(double), // Godot floats map to C# doubles
                            Variant.Type.String => typeof(string),
                            Variant.Type.Object => godotVariant.AsGodotObject()?.GetType() ?? typeof(object),
                            _ => godotVariant.Obj?.GetType() ?? typeof(object)
                        };
                    }

                    return arg.GetType();
                })];

                // Check each given parameter type against what the method wants.
                for (int i = 0; i < argTypes.Length; i++)
                {
                    Type expectedType = parameters[i].ParameterType;
                    Type actualType = argTypes[i];

                    // If a parameter isn't compatible skip this method overload.
                    if (!IsCompatible(expectedType, actualType))
                    {
                        return false;
                    }
                }

                return true;
            });
        }


        public static string GetErrorMessage(int error)
        {
            return (string)Instance.Call("_bridge_get_error_message", error);
        }


        public static string Translate(string s)
        {
            return (string)Instance.Call("_bridge_translate", s);
        }
    }


    /// <summary>
    /// A batch of things that a mutation method waits for that can be skipped. Use <see cref="WaitForSignal"/>
    /// in place of <c>ToSignal</c> to make each step of the mutation skippable. Declare the batch
    /// with <c>using</c> so that it stops listening for skips when the mutation method ends.
    /// </summary>
    public class DMMutationBatch : IDisposable
    {
        private readonly RefCounted batch = DialogueManager.Instance.Call("start_mutation_batch").As<RefCounted>();


        /// <summary>
        /// Emitted when the batch is skipped.
        /// </summary>
        public event Action? Skipped;


        public DMMutationBatch()
        {
            // A weak reference so that the connection doesn't keep the batch alive
            WeakReference<DMMutationBatch> weakThis = new(this);
            batch.Connect("skipped", Callable.From(() =>
            {
                if (weakThis.TryGetTarget(out DMMutationBatch? target))
                {
                    target.Skipped?.Invoke();
                }
            }));
        }


        /// <summary>
        /// Whether the batch was skipped.
        /// </summary>
        public bool IsSkipped => (bool)batch.Get("is_skipped");


        /// <summary>
        /// Wait for a signal, or return straight away if this batch has been (or gets) skipped.
        /// </summary>
        /// <returns><c>false</c> if the batch was skipped.</returns>
        public Task<bool> WaitForSignal(GodotObject source, StringName signal)
        {
            return Wait(batch.Call("wait_for_signal", new Signal(source, signal)));
        }


        /// <summary>
        /// Wait for a number of seconds, or return straight away if this batch has been (or gets) skipped.
        /// </summary>
        /// <returns><c>false</c> if the batch was skipped.</returns>
        public Task<bool> WaitForSeconds(double seconds)
        {
            return Wait(batch.Call("wait_for_seconds", seconds));
        }


        /// <summary>
        /// Skip the batch. Any current or future waits will return straight away. Does nothing if the
        /// batch has already been disposed.
        /// </summary>
        public void Skip()
        {
            batch.Call("skip");
        }


        /// <summary>
        /// Mark the batch as done so that it can no longer be skipped. This is called for you at
        /// the end of the method when the batch is declared with <c>using</c>. A batch that is never disposed
        /// keeps listening for skips (and can emit <see cref="Skipped"/>) until it is garbage collected.
        /// </summary>
        public void Dispose()
        {
            batch.Call("finish");
            GC.SuppressFinalize(this);
        }


        // The GDScript methods either return a value straight away or something that needs to be waited for.
        private async Task<bool> Wait(Variant result)
        {
            if (result.VariantType != Variant.Type.Object) return (bool)result;

            GodotObject state = (GodotObject)result;
            Variant[] completed = await state.ToSignal(state, "completed");
            return (bool)completed[0];
        }
    }


    /// <summary>
    /// A handle to a C# type that has no script of its own (eg. a nested class) so that dialogue can reach its static members.
    /// </summary>
    public partial class DotnetTypeReference : RefCounted
    {
        // The GDScript side of the bridge checks for this to know that it has to go via the dotnet side.
        public const string MetaName = "dialogue_manager_dotnet_type";

        private static readonly System.Collections.Generic.Dictionary<Type, DotnetTypeReference> Cache = [];

        public Type Type { get; private set; } = typeof(object);


        public static DotnetTypeReference For(Type type)
        {
            if (!Cache.TryGetValue(type, out DotnetTypeReference? reference) || !IsInstanceValid(reference))
            {
                reference = new DotnetTypeReference { Type = type };
                reference.SetMeta(MetaName, type.FullName ?? type.Name);
                Cache[type] = reference;
            }
            return reference;
        }


        public override string ToString()
        {
            return Type.FullName?.Replace('+', '.') ?? Type.Name;
        }
    }


    public partial class DialogueLine : RefCounted
    {
        /// <summary>
        /// The ID of this line
        /// </summary>
        public string Id { get; set; } = "";

        /// <summary>
        /// The internal type of this dialogue object.
        /// </summary>
        public string Type { get; set; } = "dialogue";

        /// <summary>
        /// The next line ID after this line.
        /// </summary>
        public string NextId { get; set; } = "";

        /// <summary>
        /// The character name that is saying this line.
        /// </summary>
        public string Character { get; set; } = "";

        /// <summary>
        /// The dialogue being spoken.
        /// </summary>
        public string Text { get; set; } = "";

        /// <summary>
        /// The key to use for translating this line.
        /// </summary>
        public string StaticId { get; set; } = "";

        /// <summary>
        /// A list of responses attached to this line of dialogue.
        /// </summary>
        public Array<DialogueResponse> Responses { get; } = [];

        /// <summary>
        /// How long to show this line before advancing to the next. Either a float of seconds (as a string), <c>"auto"</c>, or empty string.
        /// </summary>
        public string Time { get; private set; }

        /// <summary>
        /// A map for speed changes when typing out the dialogue text.
        /// </summary>
        public Dictionary Speeds { get; private set; } = [];

        /// <summary>
        /// A map of any mutations to run while typing out the dialogue text.
        /// </summary>
        public Array<Godot.Collections.Array> InlineMutations { get; private set; } = [];

        /// <summary>
        /// A list of lines that are spoken simultaneously with this one.
        /// </summary>
        public Array<DialogueLine> ConcurrentLines { get; } = [];

        /// <summary>
        /// A list of any extra game states to check when resolving variables and mutations.
        /// </summary>
        public Array<Variant> ExtraGameStates { get; } = [];

        /// <summary>
        /// Any #tags that were included in the line
        /// </summary>
        public Array<string> Tags { get; private set; } = [];


        public DialogueLine(RefCounted data)
        {
            Id = (string)data.Get("id");
            Type = (string)data.Get("type");
            NextId = (string)data.Get("next_id");
            Character = (string)data.Get("character");
            Text = (string)data.Get("text");
            StaticId = (string)data.Get("static_id");
            Speeds = (Dictionary)data.Get("speeds");
            InlineMutations = (Array<Godot.Collections.Array>)data.Get("inline_mutations");
            Time = (string)data.Get("time");
            Tags = (Array<string>)data.Get("tags");
            ExtraGameStates = (Array<Variant>)data.Get("extra_game_states");

            foreach (var concurrent_line_data in (Array<RefCounted>)data.Get("concurrent_lines"))
            {
                ConcurrentLines.Add(new DialogueLine(concurrent_line_data));
            }

            foreach (var response in (Array<RefCounted>)data.Get("responses"))
            {
                Responses.Add(new DialogueResponse(response));
            }
        }


        /// <summary>
        /// Restore a <see cref="DialogueLine"/> from a <see cref="ToSerialized"/> string, providing any extra
        /// game states that would have been used to fetch the line in the first place.
        /// </summary>
        /// <param name="serializedData"></param>
        /// <param name="extraGameStates">Array of extra nodes to expose as state to the dialogue</param>
        /// <returns>The restored dialogue line</returns>
        public static async Task<DialogueLine?> NewFromSerialized(string serializedData, Array<Variant>? extraGameStates = null)
        {
            string[] bits = serializedData.Split("=>");
            string[] idBits = bits[0].Split("@");
            Resource resource = ResourceLoader.Load($"uid://{idBits[0]}");
            DialogueLine? line = await DialogueManager.GetNextDialogueLine(resource, idBits[1], extraGameStates);
            if (line == null) return null;

            line.NextId = bits[1];
            return line;
        }


        /// <summary>
        /// Serialize this <see cref="DialogueLine"/> to a string. Restore with
        /// <see cref="NewFromSerialized"/>.
        /// </summary>
        /// <returns></returns>
        public string ToSerialized()
        {
            return $"{Id}=>{NextId}";
        }


        /// <summary>
        /// Check if a dialogue line has a given tag.
        /// </summary>
        /// <param name="tagName"></param>
        /// <returns></returns>
        public bool HasTag(string tagName)
        {
            if (Tags.Contains(tagName))
            {
                return true;
            }
            else
            {
                string wrapped = $"{tagName}=";
                foreach (var tag in Tags)
                {
                    if (tag.StartsWith(wrapped))
                    {
                        return true;
                    }
                }
                return false;
            }
        }


        /// <summary>
        /// Get the value of a tag if the tag is in the form of <c>tag=value</c>
        /// </summary>
        /// <param name="tagName"></param>
        /// <returns></returns>
        public string GetTagValue(string tagName)
        {
            string wrapped = $"{tagName}=";
            foreach (var tag in Tags)
            {
                if (tag.StartsWith(wrapped))
                {
                    return tag[wrapped.Length..];
                }
            }
            return "";
        }


        public override string ToString()
        {
            return Type switch
            {
                "dialogue" => $"<DialogueLine character=\"{Character}\" text=\"{Text}\">",
                "mutation" => "<DialogueLine mutation>",
                _ => "",
            };
        }
    }


    public partial class DialogueResponse(RefCounted data) : RefCounted
    {
        /// <summary>
        /// The ID of this response.
        /// </summary>
        public string Id { get; set; } = (string)data.Get("id");

        /// <summary>
        /// The ID of the next line.
        /// </summary>
        public string NextId { get; set; } = (string)data.Get("next_id");

        /// <summary>
        /// <c>true</c> if the condition of this line was met.
        /// </summary>
        public bool IsAllowed { get; set; } = (bool)data.Get("is_allowed");

        /// <summary>
        /// The original condition text.
        /// </summary>
        public string ConditionAsText { get; set; } = "";

        /// <summary>
        /// The prompt for this response.
        /// </summary>
        public string Text { get; set; } = (string)data.Get("text");

        /// <summary>
        /// The key to use for translating the text.
        /// </summary>
        public string StaticId { get; set; } = (string)data.Get("static_id");

        /// <summary>
        /// Any #tags
        /// </summary>
        public Array<string> Tags { get; private set; } = (Array<string>)data.Get("tags");


        /// <summary>
        /// Check if a dialogue line has a given tag.
        /// </summary>
        /// <param name="tagName"></param>
        /// <returns></returns>
        public bool HasTag(string tagName)
        {
            if (Tags.Contains(tagName))
            {
                return true;
            }
            else
            {
                string wrapped = $"{tagName}=";
                foreach (var tag in Tags)
                {
                    if (tag.StartsWith(wrapped))
                    {
                        return true;
                    }
                }
                return false;
            }
        }


        /// <summary>
        /// Get the value of a tag if the tag is in the form of <c>tag=value</c>
        /// </summary>
        /// <param name="tagName"></param>
        /// <returns></returns>
        public string GetTagValue(string tagName)
        {
            string wrapped = $"{tagName}=";
            foreach (var tag in Tags)
            {
                if (tag.StartsWith(wrapped))
                {
                    return tag[wrapped.Length..];
                }
            }
            return "";
        }


        public override string ToString()
        {
            return $"<DialogueResponse text=\"{Text}\"";
        }
    }
}

