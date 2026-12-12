#include "ItR2AvatarToolsLibrary.h"

#include "AnimGraphNode_RetargetPoseFromMesh.h"
#include "AnimNodes/AnimNode_RetargetPoseFromMesh.h"
#include "AnimGraphNode_Root.h"
#include "Animation/AnimBlueprint.h"
#include "Animation/AnimInstance.h"
#include "AssetToolsModule.h"
#include "EdGraph/EdGraph.h"
#include "EdGraphSchema_K2.h"
#include "EditorAssetLibrary.h"
#include "Engine/SkeletalMesh.h"
#include "Factories/AnimBlueprintFactory.h"
#include "Kismet2/BlueprintEditorUtils.h"
#include "Kismet2/KismetEditorUtilities.h"
#include "Retargeter/IKRetargeter.h"
#include "Modules/ModuleManager.h"

IMPLEMENT_MODULE(FDefaultModuleImpl, ItR2AvatarTools)

UAnimBlueprint* UItR2AvatarToolsLibrary::MakeRetargetAnimBlueprint(USkeletalMesh* TargetMesh, UIKRetargeter* Retargeter,
	const FString& PackagePath, const FString& AssetName)
{
	if (!TargetMesh || !TargetMesh->GetSkeleton() || !Retargeter)
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] need a target mesh with a skeleton and a retargeter"));
		return nullptr;
	}
	const FString ObjectPath = PackagePath / AssetName + TEXT(".") + AssetName;
	if (UEditorAssetLibrary::DoesAssetExist(ObjectPath))
	{
		UEditorAssetLibrary::DeleteAsset(ObjectPath);
	}

	UAnimBlueprintFactory* Factory = NewObject<UAnimBlueprintFactory>();
	Factory->TargetSkeleton = TargetMesh->GetSkeleton();
	Factory->PreviewSkeletalMesh = TargetMesh;
	Factory->ParentClass = UAnimInstance::StaticClass();
	Factory->BlueprintType = BPTYPE_Normal;
	IAssetTools& AssetTools = FModuleManager::LoadModuleChecked<FAssetToolsModule>("AssetTools").Get();
	UAnimBlueprint* AnimBP = Cast<UAnimBlueprint>(AssetTools.CreateAsset(AssetName, PackagePath, UAnimBlueprint::StaticClass(), Factory));
	if (!AnimBP)
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] could not create %s"), *ObjectPath);
		return nullptr;
	}

	UEdGraph* AnimGraph = nullptr;
	for (UEdGraph* Graph : AnimBP->FunctionGraphs)
	{
		if (Graph && Graph->GetFName() == UEdGraphSchema_K2::GN_AnimGraph)
		{
			AnimGraph = Graph;
		}
	}
	UAnimGraphNode_Root* Root = nullptr;
	if (AnimGraph)
	{
		for (UEdGraphNode* Node : AnimGraph->Nodes)
		{
			if (UAnimGraphNode_Root* R = Cast<UAnimGraphNode_Root>(Node))
			{
				Root = R;
			}
		}
	}
	if (!Root)
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] %s has no anim graph root"), *ObjectPath);
		return nullptr;
	}

	FGraphNodeCreator<UAnimGraphNode_RetargetPoseFromMesh> Creator(*AnimGraph);
	UAnimGraphNode_RetargetPoseFromMesh* Retarget = Creator.CreateNode();
	// Node is private in 5.5; reach it through reflection.
	FStructProperty* NodeProp = FindFProperty<FStructProperty>(UAnimGraphNode_RetargetPoseFromMesh::StaticClass(), TEXT("Node"));
	FAnimNode_RetargetPoseFromMesh* Data = NodeProp ? NodeProp->ContainerPtrToValuePtr<FAnimNode_RetargetPoseFromMesh>(Retarget) : nullptr;
	if (!Data)
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] no Node property on the retarget graph node"));
		return nullptr;
	}
	Data->bUseAttachedParent = true;
	Data->IKRetargeterAsset = Retargeter;
	Data->bSuppressWarnings = false;
	Retarget->NodePosX = Root->NodePosX - 400;
	Retarget->NodePosY = Root->NodePosY;
	Creator.Finalize();

	UEdGraphPin* Out = nullptr;
	for (UEdGraphPin* Pin : Retarget->Pins)
	{
		if (Pin->Direction == EGPD_Output) { Out = Pin; }
	}
	UEdGraphPin* In = nullptr;
	for (UEdGraphPin* Pin : Root->Pins)
	{
		if (Pin->Direction == EGPD_Input) { In = Pin; }
	}
	if (!Out || !In || !AnimGraph->GetSchema()->TryCreateConnection(Out, In))
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] could not connect the retarget node to the output pose"));
		return nullptr;
	}

	FBlueprintEditorUtils::MarkBlueprintAsStructurallyModified(AnimBP);
	FKismetEditorUtilities::CompileBlueprint(AnimBP);
	const bool bOk = AnimBP->Status != BS_Error;
	UE_LOG(LogTemp, Display, TEXT("[ItR2Tools] built %s: compile %s"), *ObjectPath, bOk ? TEXT("ok") : TEXT("FAILED"));
	UEditorAssetLibrary::SaveLoadedAsset(AnimBP, false);
	return bOk ? AnimBP : nullptr;
}
