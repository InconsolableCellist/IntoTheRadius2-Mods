#include "ItR2AvatarToolsLibrary.h"

#include "AnimGraphNode_RetargetPoseFromMesh.h"
#include "AnimNodes/AnimNode_RetargetPoseFromMesh.h"
#include "AnimGraphNode_SpringBone.h"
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

/** Sets one bone's own scale to the variable Scale (bone space), by Alpha. */
static UAnimGraphNode_ModifyBone* AddBoneScale(UEdGraph* Graph, FName Bone, FName Scale, FName Alpha, int32 X, int32 Y)
{
	FGraphNodeCreator<UAnimGraphNode_ModifyBone> Creator(*Graph);
	UAnimGraphNode_ModifyBone* Node = Creator.CreateNode();
	Node->Node.BoneToModify.BoneName = Bone;
	Node->Node.TranslationMode = BMM_Ignore;
	Node->Node.RotationMode = BMM_Ignore;
	Node->Node.ScaleMode = BMM_Replace;
	Node->Node.ScaleSpace = BCS_BoneSpace;
	Node->NodePosX = X;
	Node->NodePosY = Y;
	Creator.Finalize();
	const bool bOk = DriveByVariable(Graph, Node, TEXT("Scale"), Scale) && DriveByVariable(Graph, Node, TEXT("Alpha"), Alpha);
	if (!bOk) { UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] scale pins for %s not connected"), *Bone.ToString()); }
	return bOk ? Node : nullptr;
}

/** Re-solves one leg so its foot is at the variable Target (component space), by Alpha,
 *  bending in the plane the knee is already in. Used after the legs are scaled. */
static UAnimGraphNode_TwoBoneIK* AddLegSolve(UEdGraph* Graph, FName Foot, FName Knee, FName Target, FName Alpha, int32 X, int32 Y)
{
	FGraphNodeCreator<UAnimGraphNode_TwoBoneIK> Creator(*Graph);
	UAnimGraphNode_TwoBoneIK* IK = Creator.CreateNode();
	IK->Node.IKBone.BoneName = Foot;
	IK->Node.EffectorLocationSpace = BCS_ComponentSpace;
	IK->Node.JointTargetLocationSpace = BCS_BoneSpace;
	IK->Node.JointTarget = FBoneSocketTarget(Knee);
	IK->Node.JointTargetLocation = FVector::ZeroVector;
	IK->Node.bAllowStretching = false;
	IK->Node.bTakeRotationFromEffectorSpace = false;
	IK->Node.bMaintainEffectorRelRot = true;
	IK->Node.bAllowTwist = false;
	IK->NodePosX = X;
	IK->NodePosY = Y;
	Creator.Finalize();
	const bool bOk = DriveByVariable(Graph, IK, TEXT("EffectorLocation"), Target) && DriveByVariable(Graph, IK, TEXT("Alpha"), Alpha);
	if (!bOk) { UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] leg pins for %s not connected"), *Foot.ToString()); }
	return bOk ? IK : nullptr;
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
	// Legs (avatar with a retargeter only): the game shortens its body's legs for a shorter
	// body height setting (ABP_Main LegsScale); the avatar's are scaled to match, its feet kept
	// their size, and each leg re-solved to the foot target. LegAlpha 0 = off.
	const bool bLegs = Retargeter != nullptr;
	if (bLegs)
	{
		for (const TCHAR* Name : { TEXT("LegScale"), TEXT("FootScale"), TEXT("FootTargetL"), TEXT("FootTargetR") }) { FBlueprintEditorUtils::AddMemberVariable(AnimBP, Name, VectorType); }
		FBlueprintEditorUtils::AddMemberVariable(AnimBP, TEXT("LegAlpha"), FloatType, TEXT("0.0"));
	}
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
	TArray<UEdGraphNode*> LegChain;
	if (bLegs)
	{
		int32 Y = Root->NodePosY + 700;
		for (const TCHAR* Side : { TEXT("l"), TEXT("r") })
		{
			const FName Thigh(*FString::Printf(TEXT("thigh_%s"), Side));
			const FName Calf(*FString::Printf(TEXT("calf_%s"), Side));
			const FName Foot(*FString::Printf(TEXT("foot_%s"), Side));
			const FName Target(*FString::Printf(TEXT("FootTarget%s"), *FString(Side).ToUpper()));
			UEdGraphNode* A = AddBoneScale(AnimGraph, Thigh, TEXT("LegScale"), TEXT("LegAlpha"), Root->NodePosX - 1200, Y);
			UEdGraphNode* B = AddBoneScale(AnimGraph, Foot, TEXT("FootScale"), TEXT("LegAlpha"), Root->NodePosX - 1050, Y);
			UEdGraphNode* C = AddLegSolve(AnimGraph, Foot, Calf, Target, TEXT("LegAlpha"), Root->NodePosX - 900, Y);
			if (!A || !B || !C) { return nullptr; }
			LegChain.Append({ A, B, C });
			Y += 250;
		}
	}
	const UEdGraphSchema* Schema = AnimGraph->GetSchema();
	auto Link = [Schema](UEdGraphNode* From, UEdGraphNode* To, const TCHAR* InName)
	{
		UEdGraphPin* Out = FindPin(From, EGPD_Output);
		UEdGraphPin* In = FindPin(To, EGPD_Input, InName);
		return Out && In && Schema->TryCreateConnection(Out, In);
	};
	// Retarget -> component space -> [legs] -> hand offsets -> elbows -> ...
	UEdGraphNode* Prev = ToComponent;
	for (UEdGraphNode* N : LegChain)
	{
		if (!Link(Prev, N, TEXT("ComponentPose"))) { UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] could not connect the legs")); return nullptr; }
		Prev = N;
	}
	if (!Link(Source, ToComponent, TEXT("LocalPose")) || !Link(Prev, MoveLeft, TEXT("ComponentPose")) || !Link(MoveLeft, MoveRight, TEXT("ComponentPose"))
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

// Dynamic bones: the avatar's VRChat PhysBone chains (tools/dynamics.py) become the engine's
// own Spring Controller nodes, one per chain bone from root to tip, so nothing new runs in the
// shipped game. Each bone's position trails its animated one as a damped spring in world space
// (so turning and walking reach it), up to a cap, and the bone turns by that lag as seen from
// its parent; its children follow. AnimDynamics was tried first and blew every chain apart in game
// (2026-12-17: tips 150-180 deg off through a 12 deg cone limit, with or without its angular
// spring and the component's acceleration), and its solver ships without source to see why.
// shortcut: no gravity and no colliders; pull and spring map to stiffness and damping by
// hand-tuned scales, the angle limit to a cap on the lag.
int32 UItR2AvatarToolsLibrary::AddDynamicChains(UAnimBlueprint* AnimBP, const TArray<FItR2DynamicChain>& Chains,
	float SpringScale, float LagScale)
{
	if (!AnimBP || !AnimBP->TargetSkeleton || Chains.Num() == 0) { return 0; }
	UEdGraph* AnimGraph = nullptr;
	for (UEdGraph* Graph : AnimBP->FunctionGraphs)
	{
		if (Graph && Graph->GetFName() == UEdGraphSchema_K2::GN_AnimGraph) { AnimGraph = Graph; }
	}
	UAnimGraphNode_ComponentToLocalSpace* ToLocal = nullptr;
	for (UEdGraphNode* Node : AnimGraph ? AnimGraph->Nodes : TArray<TObjectPtr<UEdGraphNode>>())
	{
		if (UAnimGraphNode_ComponentToLocalSpace* N = Cast<UAnimGraphNode_ComponentToLocalSpace>(Node)) { ToLocal = N; }
	}
	UEdGraphPin* In = ToLocal ? FindPin(ToLocal, EGPD_Input, TEXT("ComponentPose")) : nullptr;
	if (!In || In->LinkedTo.Num() != 1)
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] %s: no component-to-local node to insert dynamics before"), *AnimBP->GetName());
		return 0;
	}
	FEdGraphPinType FloatType(UEdGraphSchema_K2::PC_Real, UEdGraphSchema_K2::PC_Float, nullptr, EPinContainerType::None, false, FEdGraphTerminalType());
	FBlueprintEditorUtils::AddMemberVariable(AnimBP, TEXT("DynAlpha"), FloatType, TEXT("1.0"));
	FBlueprintEditorUtils::MarkBlueprintAsStructurallyModified(AnimBP);
	FKismetEditorUtilities::CompileBlueprint(AnimBP);

	const FReferenceSkeleton& Ref = AnimBP->TargetSkeleton->GetReferenceSkeleton();
	const UEdGraphSchema* Schema = AnimGraph->GetSchema();
	UEdGraphPin* PrevOut = In->LinkedTo[0];
	In->BreakLinkTo(PrevOut);
	int32 Added = 0;
	int32 X = ToLocal->NodePosX, Y = ToLocal->NodePosY + 1400;
	for (const FItR2DynamicChain& C : Chains)
	{
		const int32 First = Ref.FindBoneIndex(C.First);
		const int32 Last = Ref.FindBoneIndex(C.Last);
		TArray<int32> Bones;
		for (int32 A = Last; A != INDEX_NONE; A = Ref.GetParentIndex(A))
		{
			Bones.Insert(A, 0);
			if (A == First) { break; }
		}
		if (First == INDEX_NONE || Last == INDEX_NONE || Bones.Num() == 0 || Bones[0] != First || Ref.GetParentIndex(First) == INDEX_NONE)
		{
			UE_LOG(LogTemp, Warning, TEXT("[ItR2Tools] dynamics %s..%s: not a chain in this skeleton, skipped"), *C.First.ToString(), *C.Last.ToString());
			continue;
		}
		// Natural frequency from pull (PhysBone pull 0.2 -> about 2 Hz), damping ratio from spring
		// (its bounce: 0 -> 0.9, 1 -> 0.15). The spring's mass is 1, so stiffness is omega squared.
		const double Omega = FMath::Max(2.0, SpringScale * (0.3 + C.Pull + 0.5 * C.Stiffness));
		const double Zeta = FMath::Clamp(0.9 - 0.75 * C.Spring, 0.15, 0.9);
		bool bAll = true;
		for (const int32 BoneIndex : Bones)
		{
			const FName BoneName = Ref.GetBoneName(BoneIndex);
			const double Len = Ref.GetRefBonePose()[BoneIndex].GetLocation().Size();
			if (Len < 0.1) { continue; } // a bone at its parent cannot lag behind it
			FGraphNodeCreator<UAnimGraphNode_SpringBone> Creator(*AnimGraph);
			UAnimGraphNode_SpringBone* Spring = Creator.CreateNode();
			FAnimNode_SpringBone& N = Spring->Node;
			N.SpringBone.BoneName = BoneName;
			N.SpringStiffness = Omega * Omega;
			N.SpringDamping = 2.0 * Zeta * Omega;
			N.bLimitDisplacement = true;
			N.MaxDisplacement = Len * FMath::Sin(FMath::DegreesToRadians(FMath::Clamp(C.MaxAngle, 1.0f, 80.0f))) * LagScale;
			N.ErrorResetThresh = 50.0;
			// The node returns early unless a translation channel is on (rotation alone did nothing in
			// game, 2026-12-17), so the bone also moves to its lagged place, at most MaxDisplacement.
			N.bTranslateX = N.bTranslateY = N.bTranslateZ = true;
			N.bRotateX = N.bRotateY = N.bRotateZ = true;
			Spring->NodePosX = X; Spring->NodePosY = Y;
			X -= 220;
			Creator.Finalize();
			UEdGraphPin* SIn = FindPin(Spring, EGPD_Input, TEXT("ComponentPose"));
			UEdGraphPin* SOut = FindPin(Spring, EGPD_Output);
			if (!SIn || !SOut || !Schema->TryCreateConnection(PrevOut, SIn) || !DriveByVariable(AnimGraph, Spring, TEXT("Alpha"), TEXT("DynAlpha")))
			{
				UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] dynamics %s: could not connect"), *BoneName.ToString());
				AnimGraph->RemoveNode(Spring);
				bAll = false;
				continue;
			}
			PrevOut = SOut;
		}
		UE_LOG(LogTemp, Display, TEXT("[ItR2Tools] dynamics %s..%s: %d bones, stiffness %.0f damping %.1f (%.2f Hz, ratio %.2f), lag cap %.0f deg%s"),
			*C.First.ToString(), *C.Last.ToString(), Bones.Num(), Omega * Omega, 2.0 * Zeta * Omega, Omega / (2.0 * PI), Zeta, FMath::Clamp(C.MaxAngle, 1.0f, 80.0f), bAll ? TEXT("") : TEXT(" (some not connected)"));
		++Added;
	}
	if (!Schema->TryCreateConnection(PrevOut, In))
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] dynamics: could not reconnect the output"));
		return 0;
	}
	FBlueprintEditorUtils::MarkBlueprintAsStructurallyModified(AnimBP);
	FKismetEditorUtilities::CompileBlueprint(AnimBP);
	const bool bOk = AnimBP->Status != BS_Error;
	UE_LOG(LogTemp, Display, TEXT("[ItR2Tools] dynamics: %d of %d chains added, compile %s"), Added, Chains.Num(), bOk ? TEXT("ok") : TEXT("FAILED"));
	UEditorAssetLibrary::SaveLoadedAsset(AnimBP, false);
	return bOk ? Added : 0;
}

// Face bones the mod turns itself (jaw for speech, eyes for gaze): with no morph-target material
// in the game, bones are what the game's skin material can show (2026-12-17).
int32 UItR2AvatarToolsLibrary::AddBoneTurns(UAnimBlueprint* AnimBP, const TArray<FName>& Bones)
{
	if (!AnimBP || !AnimBP->TargetSkeleton || Bones.Num() == 0) { return 0; }
	UEdGraph* AnimGraph = nullptr;
	for (UEdGraph* Graph : AnimBP->FunctionGraphs)
	{
		if (Graph && Graph->GetFName() == UEdGraphSchema_K2::GN_AnimGraph) { AnimGraph = Graph; }
	}
	UAnimGraphNode_ComponentToLocalSpace* ToLocal = nullptr;
	for (UEdGraphNode* Node : AnimGraph ? AnimGraph->Nodes : TArray<TObjectPtr<UEdGraphNode>>())
	{
		if (UAnimGraphNode_ComponentToLocalSpace* N = Cast<UAnimGraphNode_ComponentToLocalSpace>(Node)) { ToLocal = N; }
	}
	UEdGraphPin* In = ToLocal ? FindPin(ToLocal, EGPD_Input, TEXT("ComponentPose")) : nullptr;
	if (!In || In->LinkedTo.Num() != 1)
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] %s: no component-to-local node to insert bone turns before"), *AnimBP->GetName());
		return 0;
	}
	const FReferenceSkeleton& Ref = AnimBP->TargetSkeleton->GetReferenceSkeleton();
	TArray<FName> Present;
	FEdGraphPinType RotType(UEdGraphSchema_K2::PC_Struct, NAME_None, TBaseStructure<FRotator>::Get(), EPinContainerType::None, false, FEdGraphTerminalType());
	for (const FName& B : Bones)
	{
		if (Ref.FindBoneIndex(B) == INDEX_NONE) { UE_LOG(LogTemp, Display, TEXT("[ItR2Tools] bone turns: no %s in this skeleton"), *B.ToString()); continue; }
		Present.Add(B);
		FBlueprintEditorUtils::AddMemberVariable(AnimBP, FName(*(TEXT("Turn_") + B.ToString())), RotType);
	}
	if (Present.Num() == 0) { return 0; }
	FBlueprintEditorUtils::MarkBlueprintAsStructurallyModified(AnimBP);
	FKismetEditorUtilities::CompileBlueprint(AnimBP);

	const UEdGraphSchema* Schema = AnimGraph->GetSchema();
	UEdGraphPin* PrevOut = In->LinkedTo[0];
	In->BreakLinkTo(PrevOut);
	int32 Added = 0, Y = ToLocal->NodePosY - 600;
	for (const FName& B : Present)
	{
		FGraphNodeCreator<UAnimGraphNode_ModifyBone> Creator(*AnimGraph);
		UAnimGraphNode_ModifyBone* Turn = Creator.CreateNode();
		Turn->Node.BoneToModify.BoneName = B;
		Turn->Node.TranslationMode = BMM_Ignore;
		Turn->Node.RotationMode = BMM_Additive;
		Turn->Node.RotationSpace = BCS_ComponentSpace;
		Turn->Node.ScaleMode = BMM_Ignore;
		Turn->NodePosX = ToLocal->NodePosX - 250;
		Turn->NodePosY = Y;
		Y -= 250;
		Creator.Finalize();
		UEdGraphPin* TIn = FindPin(Turn, EGPD_Input, TEXT("ComponentPose"));
		UEdGraphPin* TOut = FindPin(Turn, EGPD_Output);
		if (!TIn || !TOut || !Schema->TryCreateConnection(PrevOut, TIn) || !DriveByVariable(AnimGraph, Turn, TEXT("Rotation"), FName(*(TEXT("Turn_") + B.ToString()))))
		{
			UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] bone turn %s: could not connect"), *B.ToString());
			AnimGraph->RemoveNode(Turn);
			continue;
		}
		PrevOut = TOut;
		++Added;
	}
	if (!Schema->TryCreateConnection(PrevOut, In))
	{
		UE_LOG(LogTemp, Error, TEXT("[ItR2Tools] bone turns: could not reconnect the output"));
		return 0;
	}
	FBlueprintEditorUtils::MarkBlueprintAsStructurallyModified(AnimBP);
	FKismetEditorUtilities::CompileBlueprint(AnimBP);
	const bool bOk = AnimBP->Status != BS_Error;
	UE_LOG(LogTemp, Display, TEXT("[ItR2Tools] bone turns: %d bones, compile %s"), Added, bOk ? TEXT("ok") : TEXT("FAILED"));
	UEditorAssetLibrary::SaveLoadedAsset(AnimBP, false);
	return bOk ? Added : 0;
}
