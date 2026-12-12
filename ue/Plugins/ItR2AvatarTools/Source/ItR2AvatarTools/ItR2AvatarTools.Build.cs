using UnrealBuildTool;

public class ItR2AvatarTools : ModuleRules
{
	public ItR2AvatarTools(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		PublicDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine" });
		PrivateDependencyModuleNames.AddRange(new string[] {
			"UnrealEd", "AnimGraph", "AnimGraphRuntime", "BlueprintGraph", "Kismet", "AssetTools",
			"IKRig", "IKRigDeveloper", "EditorScriptingUtilities"
		});
	}
}
