// Editor-only: Python can make IK rigs and retargeters but cannot add anim
// graph nodes, so the one anim blueprint the avatar needs is built here.
#pragma once

#include "CoreMinimal.h"
#include "Kismet/BlueprintFunctionLibrary.h"
#include "ItR2AvatarToolsLibrary.generated.h"

class UAnimBlueprint;
class UIKRetargeter;
class USkeletalMesh;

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
};
