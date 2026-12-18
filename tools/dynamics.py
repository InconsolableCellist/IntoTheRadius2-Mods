"""dynamics.py: an avatar's VRChat PhysBone chains, as bone chains the UE build can simulate.

The exporter writes each PhysBone component into the manifest's "dynamics" block:
the bones it moves (scene paths from the avatar root) and its settings. The
anim blueprint can only simulate straight chains whose bones are in the
skeleton, under the names the .glb gave them (humanoid bones take the game's
names, and bones that would clash get "_av"). So this resolves each path
through the .navatar's node list, which the .glb keeps in the same order,
splits branching components into straight chains, drops bones the skeleton
has not got, and never lets two chains simulate the same bone.

Writes avatars/<Name>.dynamics.txt beside the .glb, one chain per line:
  chain <first bone> <last bone> <bones> pull spring stiffness gravity immobile <limit> maxX maxZ
build_retarget.py reads it and the plugin adds one AnimDynamics node per line.

usage: python -I dynamics.py <manifest.json> <in.navatar> <avatar.glb> [out.txt]
"""
import json
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from navatar_to_gltf import read  # noqa: E402


def ue_name(n):
    """A bone name as the UE importer stores it: characters an object name may not hold become _
    (Bone.001 -> Bone_001; the chains under such names were all skipped on 2026-12-17)."""
    return "".join("_" if c in ' .,/:*?"<>|\'' else c for c in n)


def glb_json(path):
    b = open(path, "rb").read()
    n = struct.unpack("<I", b[12:16])[0]
    return json.loads(b[20:20 + n])


def chains(manifest, nav_nodes, glb):
    names = [ue_name(n.get("name", "")) for n in glb["nodes"]]
    joints = set()
    for s in glb.get("skins", []):
        joints.update(s["joints"])
    counts = {}
    for i in joints:
        counts[names[i]] = counts.get(names[i], 0) + 1
    # scene path (from below the root) -> navatar node index
    path_of = {}
    for i, n in enumerate(nav_nodes):
        parts, a = [], i
        while a >= 0 and nav_nodes[a]["parent"] >= 0:
            parts.append(nav_nodes[a]["name"])
            a = nav_nodes[a]["parent"]
        path_of.setdefault("/".join(reversed(parts)), i)
    used, out, skipped = set(), [], []
    for c in manifest.get("dynamics", {}).get("chains", []):
        idx = []
        for p in c.get("bones", []):
            i = path_of.get(p)
            if i is None or i not in joints or counts.get(names[i], 0) != 1:
                skipped.append((c["name"], p.split("/")[-1], "not in skeleton" if i is None or i not in joints else "name not unique"))
                continue
            idx.append(i)
        mine = set(idx)
        kids = {i: [j for j in idx if nav_nodes[j]["parent"] == i] for i in idx}
        tops = [i for i in idx if nav_nodes[i]["parent"] not in mine]
        # Straight runs: from each top, follow the first child; every other child starts a run of its own.
        starts = list(tops)
        while starts:
            s = starts.pop(0)
            run, a = [], s
            while a is not None:
                if a in used:
                    break
                run.append(a)
                ks = kids.get(a, [])
                starts.extend(ks[1:])
                a = ks[0] if ks else None
            if not run:
                continue
            used.update(run)
            out.append(dict(name=c["name"], first=names[run[0]], last=names[run[-1]], n=len(run),
                            pull=c.get("pull", 0.2), spring=c.get("spring", 0.2), stiffness=c.get("stiffness", 0.2),
                            gravity=c.get("gravity", 0.0), immobile=c.get("immobile", 0.0),
                            limit=c.get("limitType", "None"), maxX=c.get("maxAngleX", 45), maxZ=c.get("maxAngleZ", 45)))
    return out, skipped


def main():
    man, nav, glb = sys.argv[1:4]
    dst = sys.argv[4] if len(sys.argv) > 4 else os.path.splitext(glb)[0] + ".dynamics.txt"
    manifest = json.load(open(man, encoding="utf-8"))
    out, skipped = chains(manifest, read(nav)["nodes"], glb_json(glb))
    with open(dst, "w", encoding="utf-8", newline="\n") as f:
        f.write("# chain first last bones pull spring stiffness gravity immobile limit maxX maxZ (from tools/dynamics.py)\n")
        for c in out:
            f.write("chain {first} {last} {n} {pull:g} {spring:g} {stiffness:g} {gravity:g} {immobile:g} {limit} {maxX:g} {maxZ:g}\n".format(**c))
    for name, bone, why in skipped:
        print(f"skipped {name}: {bone} ({why})")
    print(f"wrote {dst}: {len(out)} chains, {sum(c['n'] for c in out)} bones, {len(skipped)} bones skipped")


if __name__ == "__main__":
    main()
