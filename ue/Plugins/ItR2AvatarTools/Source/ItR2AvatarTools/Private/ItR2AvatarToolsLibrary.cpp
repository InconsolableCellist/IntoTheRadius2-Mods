#include "ItR2AvatarToolsLibrary.h"

#include "AnimGraphNode_RetargetPoseFromMesh.h"
#include "AnimNodes/AnimNode_RetargetPoseFromMesh.h"
#include "AnimGraphNode_ComponentToLocalSpace.h"
#include "AnimGraphNode_LinkedInputPose.h"
#include "AnimGraphNode_LocalToComponentSpace.h"
#include "AnimGraphNode_ModifyBone.h"
#include "AnimGraphNode_Root.h"
#include "AnimGraphNode_TwoBoneIK.h"
#include "Animation/AnimBlueprint.h"
#include "Animation/AnimInstance.h"
#include "AssetToolsModule.h"
#include "EdGraph/EdGraph.h"
#include "EdGraphSchema_K2.h"
#include "EditorAssetLibrary.h"
#include "Engine/SkeletalMesh.h"
#include "Factories/AnimBlueprintFactory.h"
#include "K2Node_VariableGet.h"
#include "Kismet2/BlueprintEditorUtils.h"
#include "Kismet2/KismetEditorUtilities.h"
#include "Retargeter/IKRetargeter.h"
#include "Modules/ModuleManager.h"

IMPLEMENT_MODULE(FDefaultModuleImpl, ItR2AvatarTools)

static UEdGraphPin* FindPin(UEdGraphNode* Node, EEdGraphPinDirection Direction, const TCHAR* Name = nullptr)
{
	for (UEdGraphPin* Pin : Node->Pins)
	{
		if (Pin->Direction == Direction && !Pin->bHidden && (!Name || Pin->PinName == Name)) { return Pin; }
	}
	return nullptr;
}

/** Connects a new "get variable" node to an input pin. */
static bool DriveByVariable(UEdGraph* Graph, UEdGraphNode* Node, const TCHAR* PinName, FName Variable)
{
	FGraphNodeCreator<UK2Node_VariableGet> Creator(*Graph);
	UK2Node_VariableGet* Get = Creator.CreateNode();
	Get->VariableReference.SetSelfMember(Variable);
	Get->NodePosX = Node->NodePosX - 250;
	Get->NodePosY = Node->NodePosY + 150;
	Creator.Finalize();
	UEdGraphPin* Out = Get->FindPin(Variable);
	UEdGraphPin* In = FindPin(Node, EGPD_Input, PinName);
	return Out && In && Graph->GetSchema()->TryCreateConnection(Out, In);
}

/** Re-bends one arm about the shoulder-hand line so the elbow points at the variable Pole
 *  (component space), by Alpha. The hand stays where the retarget put it. */
static UAnimGraphNode_TwoBoneIK* AddElbow(UEdGraph* Graph, FName Hand, FName Pole, FName Alpha, int32 X, int32 Y)
{
	FGraphNodeCreator<UAnimGraphNode_TwoBoneIK> Creator(*Graph);
	UAnimGraphNode_TwoBoneIK* IK = Creator.CreateNode();
	IK->Node.IKBone.BoneName = Hand;
	IK->Node.EffectorLocationSpace = BCS_BoneSpace;
	IK->Node.EffectorTarget = FBoneSocketTarget(Hand);
	IK->Node.EffectorLocation = FVector::ZeroVector;
	IK->Node.JointTargetLocationSpace = BCS_ComponentSpace;
	IK->Node.bAllowStretching = false;
	IK->Node.bTakeRotationFromEffectorSpace = false;
	IK->Node.bMaintainEffectorRelRot = false;
	IK->Node.bAllowTwist = true;
	IK->NodePosX = X;
	IK->NodePosY = Y;
	Creator.Finalize();
	const bool bOk = DriveByVariable(Graph, IK, TEXT("JointTargetLocation"), Pole) && DriveByVariable(Graph, IK, TEXT("Alpha"), Alpha);
	if (!bOk) { UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] elbow pins for %s not connected"), *Hand.ToString()); }
	return bOk ? IK : nullptr;
}

/** Moves one hand (and its fingers) by the variable Offset, in component space. */
static UAnimGraphNode_ModifyBone* AddHandOffset(UEdGraph* Graph, FName Hand, FName Offset, int32 X, int32 Y)
{
	FGraphNodeCreator<UAnimGraphNode_ModifyBone> Creator(*Graph);
	UAnimGraphNode_ModifyBone* Move = Creator.CreateNode();
	Move->Node.BoneToModify.BoneName = Hand;
	Move->Node.TranslationMode = BMM_Additive;
	Move->Node.TranslationSpace = BCS_ComponentSpace;
	Move->Node.RotationMode = BMM_Ignore;
	Move->Node.ScaleMode = BMM_Ignore;
	Move->NodePosX = X;
	Move->NodePosY = Y;
	Creator.Finalize();
	const bool bOk = DriveByVariable(Graph, Move, TEXT("Translation"), Offset);
	if (!bOk) { UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] offset pin for %s not connected"), *Hand.ToString()); }
	return bOk ? Move : nullptr;
}

UAnimBlueprint* UItR2AvatarToolsLibrary::MakeRetargetAnimBlueprint(USkeletalMesh* TargetMesh, UIKRetargeter* Retargeter,
	const FString& PackagePath, const FString& AssetName)
{
	if (!TargetMesh || !TargetMesh->GetSkeleton())
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] need a target mesh with a skeleton"));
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

	// The pose to start from: the retargeted game body, or without a retargeter the pose
	// this blueprint is given (it then runs as a post-process pass on the game's own body).
	UEdGraphNode* Source = nullptr;
	if (Retargeter)
	{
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
		Source = Retarget;
	}
	else
	{
		FGraphNodeCreator<UAnimGraphNode_LinkedInputPose> Creator(*AnimGraph);
		Source = Creator.CreateNode();
		Creator.Finalize();
	}

	// Retarget -> component space -> hand offsets -> elbows -> local space -> output. The elbow
	// nodes bend each arm to wherever its hand is by then. The mod writes the variables each
	// frame; at their defaults (offset 0, Alpha 0) the nodes do nothing.
	FEdGraphPinType VectorType(UEdGraphSchema_K2::PC_Struct, NAME_None, TBaseStructure<FVector>::Get(), EPinContainerType::None, false, FEdGraphTerminalType());
	FEdGraphPinType FloatType(UEdGraphSchema_K2::PC_Real, UEdGraphSchema_K2::PC_Float, nullptr, EPinContainerType::None, false, FEdGraphTerminalType());
	for (const TCHAR* Name : { TEXT("ElbowPoleL"), TEXT("ElbowPoleR"), TEXT("HandOffsetL"), TEXT("HandOffsetR") }) { FBlueprintEditorUtils::AddMemberVariable(AnimBP, Name, VectorType); }
	for (const TCHAR* Name : { TEXT("ElbowAlphaL"), TEXT("ElbowAlphaR") }) { FBlueprintEditorUtils::AddMemberVariable(AnimBP, Name, FloatType, TEXT("0.0")); }
	FBlueprintEditorUtils::MarkBlueprintAsStructurallyModified(AnimBP);
	FKismetEditorUtilities::CompileBlueprint(AnimBP);

	FGraphNodeCreator<UAnimGraphNode_LocalToComponentSpace> ToComponentCreator(*AnimGraph);
	UAnimGraphNode_LocalToComponentSpace* ToComponent = ToComponentCreator.CreateNode();
	ToComponentCreator.Finalize();
	FGraphNodeCreator<UAnimGraphNode_ComponentToLocalSpace> ToLocalCreator(*AnimGraph);
	UAnimGraphNode_ComponentToLocalSpace* ToLocal = ToLocalCreator.CreateNode();
	ToLocalCreator.Finalize();
	UAnimGraphNode_TwoBoneIK* Left = AddElbow(AnimGraph, TEXT("hand_l"), TEXT("ElbowPoleL"), TEXT("ElbowAlphaL"), Root->NodePosX - 300, Root->NodePosY + 200);
	UAnimGraphNode_TwoBoneIK* Right = AddElbow(AnimGraph, TEXT("hand_r"), TEXT("ElbowPoleR"), TEXT("ElbowAlphaR"), Root->NodePosX - 150, Root->NodePosY + 400);
	UAnimGraphNode_ModifyBone* MoveLeft = AddHandOffset(AnimGraph, TEXT("hand_l"), TEXT("HandOffsetL"), Root->NodePosX - 600, Root->NodePosY + 200);
	UAnimGraphNode_ModifyBone* MoveRight = AddHandOffset(AnimGraph, TEXT("hand_r"), TEXT("HandOffsetR"), Root->NodePosX - 450, Root->NodePosY + 400);
	if (!Left || !Right || !MoveLeft || !MoveRight)
	{
		return nullptr;
	}
	const UEdGraphSchema* Schema = AnimGraph->GetSchema();
	auto Link = [Schema](UEdGraphNode* From, UEdGraphNode* To, const TCHAR* InName)
	{
		UEdGraphPin* Out = FindPin(From, EGPD_Output);
		UEdGraphPin* In = FindPin(To, EGPD_Input, InName);
		return Out && In && Schema->TryCreateConnection(Out, In);
	};
	if (!Link(Source, ToComponent, TEXT("LocalPose")) || !Link(ToComponent, MoveLeft, TEXT("ComponentPose")) || !Link(MoveLeft, MoveRight, TEXT("ComponentPose"))
		|| !Link(MoveRight, Left, TEXT("ComponentPose")) || !Link(Left, Right, TEXT("ComponentPose"))
		|| !Link(Right, ToLocal, TEXT("ComponentPose")) || !Link(ToLocal, Root, TEXT("Result")))
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] could not connect the anim graph"));
		return nullptr;
	}

	FBlueprintEditorUtils::MarkBlueprintAsStructurallyModified(AnimBP);
	FKismetEditorUtilities::CompileBlueprint(AnimBP);
	const bool bOk = AnimBP->Status != BS_Error;
	UE_LOG(LogTemp, Display, TEXT("[ItR2Tools] built %s: compile %s"), *ObjectPath, bOk ? TEXT("ok") : TEXT("FAILED"));
	UEditorAssetLibrary::SaveLoadedAsset(AnimBP, false);
	return bOk ? AnimBP : nullptr;
}
