// Editor-only: Python can make IK rigs and retargeters but cannot add anim
// graph nodes, so the one anim blueprint the avatar needs is built here.
#pragma once

#include "CoreMinimal.h"
#include "Kismet/BlueprintFunctionLibrary.h"
#include "ItR2AvatarToolsLibrary.generated.h"

class UAnimBlueprint;
class UIKRetargeter;
class USkeletalMesh;

/** One straight bone chain to simulate (a VRChat PhysBone, see tools/dynamics.py). */
USTRUCT(BlueprintType)
struct FItR2DynamicChain
{
	GENERATED_BODY()
	UPROPERTY(BlueprintReadWrite, Category = "ItR2") FName First;
	UPROPERTY(BlueprintReadWrite, Category = "ItR2") FName Last;
	/** PhysBone pull, spring (bounce), stiffness, gravity and immobile, each 0..1. */
	UPROPERTY(BlueprintReadWrite, Category = "ItR2") float Pull = 0.2f;
	UPROPERTY(BlueprintReadWrite, Category = "ItR2") float Spring = 0.2f;
	UPROPERTY(BlueprintReadWrite, Category = "ItR2") float Stiffness = 0.2f;
	UPROPERTY(BlueprintReadWrite, Category = "ItR2") float Gravity = 0.0f;
	UPROPERTY(BlueprintReadWrite, Category = "ItR2") float Immobile = 0.0f;
	/** Cone half-angle in degrees each bone may swing from its pose. */
	UPROPERTY(BlueprintReadWrite, Category = "ItR2") float MaxAngle = 45.0f;
};

UCLASS()
class ITR2AVATARTOOLS_API UItR2AvatarToolsLibrary : public UBlueprintFunctionLibrary
{
	GENERATED_BODY()
public:
	/** Creates (or rebuilds) <PackagePath>/<AssetName>: an anim blueprint for TargetMesh's
	 *  skeleton whose graph is Retarget Pose From Mesh (source = attached parent) -> hand offsets
	 *  -> elbows -> Output Pose. Without a Retargeter it starts from its input pose instead
	 *  (a post-process anim blueprint for a mesh that already has an animation). */
	UFUNCTION(BlueprintCallable, Category = "ItR2")
	static UAnimBlueprint* MakeRetargetAnimBlueprint(USkeletalMesh* TargetMesh, UIKRetargeter* Retargeter,
		const FString& PackagePath, const FString& AssetName);

	/** Adds a Spring Controller node per chain bone to an anim blueprint made above, between
	 *  the elbows and the conversion back to local space, all driven by the float variable
	 *  DynAlpha (1 = on, 0 = off and not simulated). SpringScale (rad/s per unit of PhysBone
	 *  pull) sets how fast the bones follow, LagScale how far they may trail. Returns the
	 *  number of chains added. */
	UFUNCTION(BlueprintCallable, Category = "ItR2")
	static int32 AddDynamicChains(UAnimBlueprint* AnimBP, const TArray<FItR2DynamicChain>& Chains,
		float SpringScale = 15.0f, float LagScale = 1.0f);

	/** Adds a Modify Bone node per bone, just before the conversion back to local space, that
	 *  turns the bone about its own origin by the rotator variable Turn_<Bone> (component space,
	 *  added to its pose; zero = no change). For the face: jaw and eyes, which the mod turns each
	 *  frame. Bones the skeleton lacks are skipped. Returns the number of bones added. */
	UFUNCTION(BlueprintCallable, Category = "ItR2")
	static int32 AddBoneTurns(UAnimBlueprint* AnimBP, const TArray<FName>& Bones);
};
