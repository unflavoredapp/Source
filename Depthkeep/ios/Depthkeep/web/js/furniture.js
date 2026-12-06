import * as THREE from "three";
import { getLootTopTexture } from "./textures.js";

function mat(color, opts = {}) {
  return new THREE.MeshLambertMaterial({ color, ...opts });
}

function box(w, h, d, color, x, y, z, opts) {
  const m = new THREE.Mesh(new THREE.BoxGeometry(w, h, d), mat(color, opts));
  m.position.set(x, y, z);
  return m;
}

/** Build a decorative furniture mesh centered in a 1x1 floor cell. */
export function createFurnitureMesh(shape, color) {
  const g = new THREE.Group();
  const wood = color || 0x8b5a2b;
  const dark = 0x3a2a1c;
  const cloth = 0x6b3a4a;
  const metal = 0x6a6a6a;

  switch (shape) {
    case "chair": {
      g.add(box(0.55, 0.08, 0.55, wood, 0, 0.42, 0));
      g.add(box(0.55, 0.55, 0.08, wood, 0, 0.72, -0.24));
      g.add(box(0.08, 0.42, 0.08, dark, -0.2, 0.21, -0.2));
      g.add(box(0.08, 0.42, 0.08, dark, 0.2, 0.21, -0.2));
      g.add(box(0.08, 0.42, 0.08, dark, -0.2, 0.21, 0.2));
      g.add(box(0.08, 0.42, 0.08, dark, 0.2, 0.21, 0.2));
      break;
    }
    case "stool": {
      g.add(box(0.42, 0.08, 0.42, wood, 0, 0.38, 0));
      g.add(box(0.08, 0.38, 0.08, dark, -0.14, 0.19, -0.14));
      g.add(box(0.08, 0.38, 0.08, dark, 0.14, 0.19, -0.14));
      g.add(box(0.08, 0.38, 0.08, dark, -0.14, 0.19, 0.14));
      g.add(box(0.08, 0.38, 0.08, dark, 0.14, 0.19, 0.14));
      break;
    }
    case "table": {
      g.add(box(0.9, 0.08, 0.9, wood, 0, 0.72, 0));
      g.add(box(0.1, 0.7, 0.1, dark, -0.35, 0.35, -0.35));
      g.add(box(0.1, 0.7, 0.1, dark, 0.35, 0.35, -0.35));
      g.add(box(0.1, 0.7, 0.1, dark, -0.35, 0.35, 0.35));
      g.add(box(0.1, 0.7, 0.1, dark, 0.35, 0.35, 0.35));
      break;
    }
    case "desk": {
      g.add(box(0.95, 0.08, 0.55, wood, 0, 0.7, 0));
      g.add(box(0.95, 0.45, 0.1, wood, 0, 0.42, -0.22));
      g.add(box(0.12, 0.7, 0.5, dark, -0.4, 0.35, 0));
      g.add(box(0.12, 0.7, 0.5, dark, 0.4, 0.35, 0));
      break;
    }
    case "bed": {
      g.add(box(0.95, 0.18, 0.95, wood, 0, 0.18, 0));
      g.add(box(0.9, 0.14, 0.7, cloth, 0, 0.32, 0.05));
      g.add(box(0.9, 0.12, 0.22, 0xd8cbb5, 0, 0.34, -0.32));
      g.add(box(0.95, 0.45, 0.08, wood, 0, 0.4, -0.44));
      break;
    }
    case "sofa": {
      g.add(box(0.95, 0.22, 0.55, 0x4a5e72, 0, 0.28, 0.05));
      g.add(box(0.95, 0.4, 0.12, 0x3a4a5a, 0, 0.45, -0.22));
      g.add(box(0.12, 0.35, 0.55, 0x3a4a5a, -0.42, 0.4, 0.05));
      g.add(box(0.12, 0.35, 0.55, 0x3a4a5a, 0.42, 0.4, 0.05));
      break;
    }
    case "chest": {
      g.add(box(0.7, 0.45, 0.45, wood, 0, 0.28, 0));
      g.add(box(0.72, 0.08, 0.47, dark, 0, 0.52, 0));
      g.add(box(0.12, 0.08, 0.06, 0xd4a35c, 0, 0.36, 0.24));
      break;
    }
    case "cabinet": {
      g.add(box(0.7, 0.95, 0.4, wood, 0, 0.48, 0));
      g.add(box(0.02, 0.7, 0.02, dark, 0, 0.5, 0.21));
      g.add(box(0.08, 0.04, 0.04, 0xd4a35c, 0.15, 0.5, 0.22));
      g.add(box(0.08, 0.04, 0.04, 0xd4a35c, -0.15, 0.5, 0.22));
      break;
    }
    case "bookshelf": {
      g.add(box(0.85, 0.95, 0.35, wood, 0, 0.48, 0));
      g.add(box(0.75, 0.06, 0.28, dark, 0, 0.3, 0.02));
      g.add(box(0.75, 0.06, 0.28, dark, 0, 0.55, 0.02));
      g.add(box(0.75, 0.06, 0.28, dark, 0, 0.8, 0.02));
      g.add(box(0.12, 0.18, 0.08, 0xa83828, -0.25, 0.42, 0.12));
      g.add(box(0.12, 0.18, 0.08, 0x2f4f8e, -0.08, 0.42, 0.12));
      g.add(box(0.12, 0.18, 0.08, 0x3f6b4a, 0.1, 0.42, 0.12));
      g.add(box(0.12, 0.18, 0.08, 0xb8963b, 0.28, 0.42, 0.12));
      break;
    }
    case "throne": {
      g.add(box(0.7, 0.18, 0.65, 0x8a6b2e, 0, 0.45, 0));
      g.add(box(0.7, 0.85, 0.12, 0x8a6b2e, 0, 0.9, -0.26));
      g.add(box(0.12, 0.45, 0.65, 0x6e5520, -0.3, 0.7, 0));
      g.add(box(0.12, 0.45, 0.65, 0x6e5520, 0.3, 0.7, 0));
      g.add(box(0.2, 0.1, 0.1, 0xd4a35c, 0, 1.35, -0.26));
      break;
    }
    case "carpet": {
      g.add(box(0.95, 0.04, 0.95, color || 0x8e2f2f, 0, 0.02, 0));
      break;
    }
    case "lantern": {
      g.add(box(0.18, 0.35, 0.18, metal, 0, 0.45, 0));
      g.add(box(0.22, 0.08, 0.22, dark, 0, 0.64, 0));
      const glow = box(0.14, 0.18, 0.14, 0xffc56e, 0, 0.48, 0, { emissive: 0xffa040, emissiveIntensity: 0.85 });
      g.add(glow);
      break;
    }
    case "plant": {
      g.add(box(0.35, 0.28, 0.35, 0x7a4a32, 0, 0.14, 0));
      g.add(box(0.12, 0.35, 0.12, 0x3f6b4a, 0, 0.45, 0));
      g.add(box(0.28, 0.12, 0.28, 0x4f7a45, 0, 0.62, 0));
      break;
    }
    case "barrel": {
      g.add(box(0.55, 0.7, 0.55, wood, 0, 0.35, 0));
      g.add(box(0.58, 0.06, 0.58, metal, 0, 0.18, 0));
      g.add(box(0.58, 0.06, 0.58, metal, 0, 0.52, 0));
      break;
    }
    case "crate": {
      g.add(box(0.65, 0.5, 0.65, wood, 0, 0.25, 0));
      g.add(box(0.68, 0.04, 0.04, dark, 0, 0.25, 0));
      g.add(box(0.04, 0.04, 0.68, dark, 0, 0.25, 0));
      break;
    }
    case "stove": {
      g.add(box(0.7, 0.55, 0.55, 0x3a3a3a, 0, 0.28, 0));
      g.add(box(0.2, 0.45, 0.2, metal, 0.15, 0.75, -0.1));
      g.add(box(0.35, 0.08, 0.35, 0x222222, 0, 0.58, 0.05));
      g.add(box(0.2, 0.08, 0.2, 0xff6a2a, 0, 0.3, 0.28, { emissive: 0xff4a10, emissiveIntensity: 0.6 }));
      break;
    }
    case "curtain": {
      g.add(box(0.7, 0.95, 0.06, cloth, 0, 0.5, 0));
      g.add(box(0.75, 0.06, 0.08, dark, 0, 0.95, 0));
      break;
    }
    case "window": {
      g.add(box(0.85, 0.85, 0.08, wood, 0, 0.5, 0));
      g.add(box(0.65, 0.65, 0.04, 0x9ec9d4, 0, 0.5, 0.02, { transparent: true, opacity: 0.55 }));
      g.add(box(0.04, 0.65, 0.05, wood, 0, 0.5, 0.03));
      g.add(box(0.65, 0.04, 0.05, wood, 0, 0.5, 0.03));
      break;
    }
    case "door": {
      // Tall leaf for 2-block keep doorway
      g.add(box(0.72, 1.85, 0.1, wood, 0, 0.92, 0));
      g.add(box(0.08, 0.08, 0.06, 0xd4a35c, 0.24, 0.95, 0.06));
      g.add(box(0.7, 0.04, 0.04, dark, 0, 0.92, 0.04));
      break;
    }
    case "banner": {
      g.add(box(0.06, 0.95, 0.06, dark, 0, 0.5, -0.2));
      g.add(box(0.55, 0.7, 0.04, color || 0xa83828, 0, 0.55, -0.1));
      break;
    }
    case "loot": {
      // Pedestal + grit sides
      g.add(box(0.94, 0.55, 0.94, 0x6b2a1a, 0, 0.28, 0));
      g.add(box(0.98, 0.06, 0.98, 0xd4a017, 0, 0.58, 0, { emissive: 0xa07010, emissiveIntensity: 0.25 }));
      // Detail plate sits right on top of the block
      const lid = new THREE.Mesh(
        new THREE.PlaneGeometry(0.9, 0.9),
        new THREE.MeshLambertMaterial({
          map: getLootTopTexture(),
          emissive: 0x332200,
          emissiveIntensity: 0.45,
        })
      );
      lid.rotation.x = -Math.PI / 2;
      lid.position.set(0, 0.62, 0);
      g.add(lid);
      const gem = box(0.12, 0.12, 0.12, 0xffe080, 0, 0.72, 0, {
        emissive: 0xffaa00,
        emissiveIntensity: 1.2,
      });
      g.add(gem);
      const glow = new THREE.PointLight(0xffaa33, 1.1, 6);
      glow.position.set(0, 0.85, 0);
      g.add(glow);
      break;
    }
    case "stairs": {
      g.add(box(0.95, 0.48, 0.48, wood, 0, 0.24, 0.24));
      g.add(box(0.95, 0.95, 0.48, wood, 0, 0.48, -0.24));
      break;
    }
    case "slab": {
      g.add(box(0.95, 0.45, 0.95, wood, 0, 0.22, 0));
      break;
    }
    case "fence": {
      g.add(box(0.12, 0.85, 0.12, wood, -0.28, 0.42, 0));
      g.add(box(0.12, 0.85, 0.12, wood, 0.28, 0.42, 0));
      g.add(box(0.7, 0.1, 0.08, dark, 0, 0.55, 0));
      g.add(box(0.7, 0.1, 0.08, dark, 0, 0.3, 0));
      break;
    }
    case "pillar": {
      g.add(box(0.55, 0.95, 0.55, wood, 0, 0.48, 0));
      g.add(box(0.7, 0.1, 0.7, dark, 0, 0.08, 0));
      g.add(box(0.7, 0.1, 0.7, dark, 0, 0.92, 0));
      break;
    }
    case "lamp_post": {
      g.add(box(0.1, 0.95, 0.1, metal, 0, 0.48, 0));
      g.add(box(0.28, 0.28, 0.28, 0xffc56e, 0, 0.95, 0, { emissive: 0xffa040, emissiveIntensity: 0.9 }));
      break;
    }
    case "bench": {
      g.add(box(0.95, 0.1, 0.4, wood, 0, 0.42, 0));
      g.add(box(0.1, 0.4, 0.1, dark, -0.35, 0.2, -0.12));
      g.add(box(0.1, 0.4, 0.1, dark, 0.35, 0.2, -0.12));
      g.add(box(0.1, 0.4, 0.1, dark, -0.35, 0.2, 0.12));
      g.add(box(0.1, 0.4, 0.1, dark, 0.35, 0.2, 0.12));
      break;
    }
    case "anvil": {
      g.add(box(0.55, 0.25, 0.4, metal, 0, 0.2, 0));
      g.add(box(0.75, 0.2, 0.35, 0x4a4a4a, 0, 0.4, 0));
      g.add(box(0.35, 0.15, 0.55, metal, 0, 0.55, 0));
      break;
    }
    case "altar": {
      g.add(box(0.85, 0.55, 0.55, wood, 0, 0.28, 0));
      g.add(box(0.95, 0.1, 0.65, 0xd4a017, 0, 0.58, 0));
      g.add(box(0.2, 0.15, 0.2, 0xffe080, 0, 0.7, 0, { emissive: 0xffaa00, emissiveIntensity: 0.5 }));
      break;
    }
    case "statue": {
      const stone = color || 0x8a8680;
      g.add(box(0.35, 0.25, 0.35, stone, 0, 0.12, 0));
      g.add(box(0.28, 0.55, 0.22, stone, 0, 0.5, 0));
      g.add(box(0.22, 0.22, 0.22, stone, 0, 0.85, 0));
      break;
    }
    case "spikes": {
      g.add(box(0.12, 0.55, 0.12, metal, -0.25, 0.28, -0.2));
      g.add(box(0.12, 0.7, 0.12, metal, 0.05, 0.35, 0.1));
      g.add(box(0.12, 0.45, 0.12, metal, 0.28, 0.22, -0.15));
      g.add(box(0.12, 0.6, 0.12, metal, -0.1, 0.3, 0.25));
      break;
    }
    case "shelf": {
      g.add(box(0.9, 0.08, 0.35, wood, 0, 0.55, 0));
      g.add(box(0.9, 0.08, 0.35, wood, 0, 0.3, 0));
      g.add(box(0.08, 0.55, 0.35, dark, -0.4, 0.4, 0));
      g.add(box(0.08, 0.55, 0.35, dark, 0.4, 0.4, 0));
      break;
    }

    // —— Underground / bunker ——
    case "timber_support":
    case "support_frame": {
      g.add(box(0.14, 0.95, 0.14, wood, -0.35, 0.48, -0.35));
      g.add(box(0.14, 0.95, 0.14, wood, 0.35, 0.48, -0.35));
      g.add(box(0.14, 0.95, 0.14, wood, -0.35, 0.48, 0.35));
      g.add(box(0.14, 0.95, 0.14, wood, 0.35, 0.48, 0.35));
      g.add(box(0.9, 0.12, 0.14, wood, 0, 0.9, -0.35));
      g.add(box(0.9, 0.12, 0.14, wood, 0, 0.9, 0.35));
      g.add(box(0.14, 0.12, 0.9, wood, -0.35, 0.9, 0));
      g.add(box(0.14, 0.12, 0.9, wood, 0.35, 0.9, 0));
      break;
    }
    case "timber_brace":
    case "beam": {
      g.add(box(0.95, 0.14, 0.18, wood, 0, 0.85, 0));
      g.add(box(0.14, 0.7, 0.14, dark, -0.35, 0.4, 0));
      g.add(box(0.14, 0.7, 0.14, dark, 0.35, 0.4, 0));
      g.add(box(0.08, 0.55, 0.08, wood, 0, 0.55, 0));
      g.rotation.z = shape === "timber_brace" ? 0.35 : 0;
      break;
    }
    case "stone_arch":
    case "reinforced_arch":
    case "archway": {
      const c = color || 0x8a8680;
      g.add(box(0.2, 0.75, 0.35, c, -0.35, 0.38, 0));
      g.add(box(0.2, 0.75, 0.35, c, 0.35, 0.38, 0));
      g.add(box(0.9, 0.22, 0.35, c, 0, 0.85, 0));
      if (shape === "reinforced_arch") {
        g.add(box(0.95, 0.08, 0.4, metal, 0, 0.95, 0));
      }
      break;
    }
    case "tunnel_wall": {
      g.add(box(0.95, 0.95, 0.28, color || 0x7a766e, 0, 0.48, -0.3));
      break;
    }
    case "tunnel_ceiling": {
      g.add(box(0.95, 0.22, 0.95, color || 0x7a766e, 0, 0.88, 0));
      break;
    }
    case "shaft_ladder":
    case "mine_ladder": {
      g.add(box(0.08, 0.95, 0.08, wood, -0.2, 0.48, 0.35));
      g.add(box(0.08, 0.95, 0.08, wood, 0.2, 0.48, 0.35));
      for (let i = 0; i < 5; i++) {
        g.add(box(0.48, 0.06, 0.08, dark, 0, 0.15 + i * 0.18, 0.35));
      }
      break;
    }
    case "trapdoor":
    case "steel_hatch":
    case "hatch": {
      const c = shape === "steel_hatch" ? metal : wood;
      g.add(box(0.9, 0.08, 0.9, c, 0, 0.06, 0));
      g.add(box(0.16, 0.06, 0.08, 0xd4a35c, 0.25, 0.12, 0));
      break;
    }
    case "drain_grate": {
      g.add(box(0.85, 0.06, 0.85, metal, 0, 0.04, 0));
      g.add(box(0.7, 0.04, 0.06, dark, 0, 0.08, -0.2));
      g.add(box(0.7, 0.04, 0.06, dark, 0, 0.08, 0));
      g.add(box(0.7, 0.04, 0.06, dark, 0, 0.08, 0.2));
      break;
    }
    case "ventilation_fan":
    case "industrial_fan": {
      g.add(box(0.7, 0.12, 0.7, metal, 0, 0.5, 0));
      g.add(box(0.55, 0.08, 0.12, dark, 0, 0.55, 0));
      g.add(box(0.12, 0.08, 0.55, dark, 0, 0.55, 0));
      g.add(box(0.18, 0.18, 0.18, 0x444444, 0, 0.55, 0));
      break;
    }
    case "air_duct":
    case "cable_conduit": {
      g.add(box(0.55, 0.35, 0.95, metal, 0, 0.7, 0));
      g.add(box(0.45, 0.08, 0.08, dark, 0, 0.7, 0.4));
      break;
    }
    case "water_pipe":
    case "power_cable": {
      g.add(box(0.22, 0.22, 0.95, color || 0xb86838, 0, 0.55, 0));
      g.add(box(0.28, 0.28, 0.1, metal, 0, 0.55, -0.4));
      g.add(box(0.28, 0.28, 0.1, metal, 0, 0.55, 0.4));
      break;
    }
    case "reinforced_door":
    case "bulkhead_door": {
      g.add(box(0.75, 0.95, 0.12, metal, 0, 0.48, 0));
      g.add(box(0.1, 0.1, 0.08, 0xd4a35c, 0.25, 0.45, 0.08));
      g.add(box(0.6, 0.08, 0.04, dark, 0, 0.7, 0.07));
      g.add(box(0.6, 0.08, 0.04, dark, 0, 0.3, 0.07));
      break;
    }
    case "mine_cart": {
      g.add(box(0.7, 0.35, 0.55, metal, 0, 0.35, 0));
      g.add(box(0.12, 0.12, 0.12, dark, -0.28, 0.1, -0.2));
      g.add(box(0.12, 0.12, 0.12, dark, 0.28, 0.1, -0.2));
      g.add(box(0.12, 0.12, 0.12, dark, -0.28, 0.1, 0.2));
      g.add(box(0.12, 0.12, 0.12, dark, 0.28, 0.1, 0.2));
      break;
    }
    case "rail_track": {
      g.add(box(0.95, 0.06, 0.12, wood, 0, 0.04, -0.25));
      g.add(box(0.95, 0.06, 0.12, wood, 0, 0.04, 0.25));
      g.add(box(0.08, 0.05, 0.7, metal, -0.2, 0.08, 0));
      g.add(box(0.08, 0.05, 0.7, metal, 0.2, 0.08, 0));
      break;
    }

    // —— Survival / camp ——
    case "fireplace":
    case "firepit": {
      g.add(box(0.85, 0.35, 0.7, color || 0x6a6660, 0, 0.18, 0));
      g.add(box(0.35, 0.2, 0.35, 0xff6a2a, 0, 0.4, 0, { emissive: 0xff4a10, emissiveIntensity: 0.7 }));
      if (shape === "fireplace") g.add(box(0.5, 0.55, 0.2, color || 0x6a6660, 0, 0.65, -0.25));
      break;
    }
    case "wood_stove": {
      g.add(box(0.65, 0.55, 0.55, metal, 0, 0.3, 0));
      g.add(box(0.18, 0.5, 0.18, dark, 0.15, 0.75, -0.1));
      g.add(box(0.25, 0.08, 0.25, 0xff6a2a, 0, 0.35, 0.28, { emissive: 0xff4a10, emissiveIntensity: 0.5 }));
      break;
    }
    case "cooking_pot": {
      g.add(box(0.45, 0.35, 0.45, metal, 0, 0.28, 0));
      g.add(box(0.5, 0.06, 0.5, dark, 0, 0.48, 0));
      g.add(box(0.08, 0.08, 0.55, metal, 0, 0.4, 0));
      break;
    }
    case "grill": {
      g.add(box(0.7, 0.12, 0.5, metal, 0, 0.45, 0));
      g.add(box(0.08, 0.4, 0.08, dark, -0.28, 0.2, -0.18));
      g.add(box(0.08, 0.4, 0.08, dark, 0.28, 0.2, -0.18));
      g.add(box(0.08, 0.4, 0.08, dark, -0.28, 0.2, 0.18));
      g.add(box(0.08, 0.4, 0.08, dark, 0.28, 0.2, 0.18));
      break;
    }
    case "bedroll":
    case "sleeping_bag": {
      g.add(box(0.9, 0.12, 0.45, color || 0x3a5a40, 0, 0.08, 0));
      g.add(box(0.35, 0.1, 0.4, 0xd8cbb5, -0.25, 0.14, 0));
      break;
    }
    case "cot": {
      g.add(box(0.9, 0.08, 0.45, wood, 0, 0.4, 0));
      g.add(box(0.85, 0.06, 0.4, cloth, 0, 0.46, 0));
      g.add(box(0.08, 0.4, 0.08, dark, -0.35, 0.2, -0.15));
      g.add(box(0.08, 0.4, 0.08, dark, 0.35, 0.2, -0.15));
      g.add(box(0.08, 0.4, 0.08, dark, -0.35, 0.2, 0.15));
      g.add(box(0.08, 0.4, 0.08, dark, 0.35, 0.2, 0.15));
      break;
    }
    case "hammock": {
      g.add(box(0.08, 0.7, 0.08, wood, -0.4, 0.5, 0));
      g.add(box(0.08, 0.7, 0.08, wood, 0.4, 0.5, 0));
      g.add(box(0.85, 0.08, 0.4, color || 0xc8b890, 0, 0.45, 0));
      break;
    }
    case "rucksack": {
      g.add(box(0.4, 0.5, 0.28, color || 0x4a5a38, 0, 0.3, 0));
      g.add(box(0.08, 0.35, 0.06, dark, -0.15, 0.35, 0.16));
      g.add(box(0.08, 0.35, 0.06, dark, 0.15, 0.35, 0.16));
      break;
    }
    case "supply_crate":
    case "food_barrel": {
      if (shape === "food_barrel") {
        g.add(box(0.55, 0.7, 0.55, wood, 0, 0.35, 0));
        g.add(box(0.58, 0.06, 0.58, metal, 0, 0.18, 0));
      } else {
        g.add(box(0.7, 0.55, 0.7, wood, 0, 0.28, 0));
        g.add(box(0.74, 0.05, 0.05, dark, 0, 0.28, 0));
      }
      break;
    }
    case "oil_lamp":
    case "candle":
    case "wall_lantern":
    case "torch_holder":
    case "flood_light":
    case "neon_tube":
    case "signal_lamp": {
      g.add(box(0.16, 0.28, 0.16, metal, 0, 0.35, shape === "wall_lantern" ? 0.3 : 0));
      g.add(
        box(0.12, 0.16, 0.12, 0xffc56e, 0, 0.4, shape === "wall_lantern" ? 0.3 : 0, {
          emissive: 0xffa040,
          emissiveIntensity: 0.9,
        })
      );
      break;
    }
    case "workbench":
    case "chopping_block": {
      g.add(box(0.9, 0.1, 0.6, wood, 0, 0.7, 0));
      g.add(box(0.12, 0.7, 0.12, dark, -0.35, 0.35, -0.2));
      g.add(box(0.12, 0.7, 0.12, dark, 0.35, 0.35, -0.2));
      g.add(box(0.12, 0.7, 0.12, dark, -0.35, 0.35, 0.2));
      g.add(box(0.12, 0.7, 0.12, dark, 0.35, 0.35, 0.2));
      break;
    }
    case "tool_rack": {
      g.add(box(0.9, 0.08, 0.1, wood, 0, 0.7, 0.35));
      g.add(box(0.08, 0.55, 0.08, metal, -0.25, 0.45, 0.35));
      g.add(box(0.08, 0.45, 0.08, metal, 0, 0.5, 0.35));
      g.add(box(0.08, 0.5, 0.08, metal, 0.25, 0.48, 0.35));
      break;
    }
    case "tent":
    case "canvas_shelter": {
      g.add(box(0.95, 0.08, 0.7, color || 0xc8b890, 0, 0.75, 0));
      g.add(box(0.08, 0.75, 0.08, wood, -0.4, 0.38, -0.25));
      g.add(box(0.08, 0.75, 0.08, wood, 0.4, 0.38, -0.25));
      g.add(box(0.08, 0.55, 0.08, wood, -0.4, 0.28, 0.25));
      g.add(box(0.08, 0.55, 0.08, wood, 0.4, 0.28, 0.25));
      g.add(box(0.9, 0.7, 0.06, color || 0xc8b890, 0, 0.4, -0.3));
      break;
    }
    case "drying_rack": {
      g.add(box(0.08, 0.85, 0.08, wood, -0.35, 0.42, 0));
      g.add(box(0.08, 0.85, 0.08, wood, 0.35, 0.42, 0));
      g.add(box(0.8, 0.06, 0.06, wood, 0, 0.75, 0));
      g.add(box(0.8, 0.06, 0.06, wood, 0, 0.5, 0));
      break;
    }
    case "rain_barrel":
    case "water_collector":
    case "wash_basin": {
      g.add(box(0.55, 0.55, 0.55, color || wood, 0, 0.3, 0));
      g.add(box(0.45, 0.08, 0.45, 0x3a6a8a, 0, 0.55, 0));
      break;
    }

    // —— Industrial ——
    case "generator":
    case "steam_boiler":
    case "fuel_tank":
    case "battery_bank":
    case "transformer": {
      g.add(box(0.8, 0.7, 0.6, metal, 0, 0.38, 0));
      g.add(box(0.25, 0.25, 0.25, 0x2a8a40, 0.25, 0.55, 0.2, { emissive: 0x104018, emissiveIntensity: 0.4 }));
      g.add(box(0.15, 0.35, 0.15, dark, -0.25, 0.75, 0));
      break;
    }
    case "electric_motor":
    case "gear_assembly":
    case "piston":
    case "hydraulic_cylinder":
    case "pump": {
      g.add(box(0.5, 0.4, 0.5, metal, 0, 0.3, 0));
      g.add(box(0.25, 0.25, 0.55, dark, 0, 0.35, 0));
      g.add(box(0.35, 0.12, 0.12, 0xd4a35c, 0, 0.55, 0));
      break;
    }
    case "conveyor_belt": {
      g.add(box(0.95, 0.12, 0.45, dark, 0, 0.35, 0));
      g.add(box(0.12, 0.3, 0.12, metal, -0.4, 0.2, -0.15));
      g.add(box(0.12, 0.3, 0.12, metal, 0.4, 0.2, -0.15));
      g.add(box(0.12, 0.3, 0.12, metal, -0.4, 0.2, 0.15));
      g.add(box(0.12, 0.3, 0.12, metal, 0.4, 0.2, 0.15));
      break;
    }
    case "pressure_gauge":
    case "control_panel":
    case "switchboard":
    case "junction_box":
    case "wall_outlet": {
      g.add(box(0.55, 0.7, 0.12, metal, 0, 0.5, 0.35));
      g.add(box(0.2, 0.2, 0.06, 0x2a8a40, -0.12, 0.55, 0.4, { emissive: 0x104018, emissiveIntensity: 0.5 }));
      g.add(box(0.2, 0.12, 0.06, 0xc03030, 0.12, 0.4, 0.4));
      break;
    }
    case "elevator_cage": {
      g.add(box(0.9, 0.08, 0.9, metal, 0, 0.06, 0));
      g.add(box(0.08, 0.95, 0.08, metal, -0.4, 0.5, -0.4));
      g.add(box(0.08, 0.95, 0.08, metal, 0.4, 0.5, -0.4));
      g.add(box(0.08, 0.95, 0.08, metal, -0.4, 0.5, 0.4));
      g.add(box(0.08, 0.95, 0.08, metal, 0.4, 0.5, 0.4));
      g.add(box(0.9, 0.06, 0.06, metal, 0, 0.9, -0.4));
      break;
    }
    case "mining_drill": {
      g.add(box(0.55, 0.45, 0.55, metal, 0, 0.4, 0));
      g.add(box(0.2, 0.55, 0.2, dark, 0, 0.2, 0.35));
      g.add(box(0.12, 0.12, 0.35, 0xd4a35c, 0, 0.15, 0.55));
      break;
    }
    case "water_wheel": {
      g.add(box(0.15, 0.15, 0.15, metal, 0, 0.5, 0));
      for (let i = 0; i < 6; i++) {
        const a = (i / 6) * Math.PI * 2;
        g.add(box(0.12, 0.45, 0.08, wood, Math.cos(a) * 0.3, 0.5 + Math.sin(a) * 0.3, 0));
      }
      break;
    }

    // —— Architecture ——
    case "inner_corner":
    case "outer_corner":
    case "rounded_corner": {
      g.add(box(0.5, 0.95, 0.5, color || wood, -0.22, 0.48, -0.22));
      if (shape !== "inner_corner") g.add(box(0.35, 0.95, 0.35, color || wood, 0.2, 0.48, 0.2));
      break;
    }
    case "sloped_wall":
    case "roof_ridge":
    case "roof_corner":
    case "roof_tile":
    case "panel": {
      const m = new THREE.Mesh(new THREE.BoxGeometry(0.95, 0.55, 0.95), mat(color || wood));
      m.position.set(0, 0.4, 0);
      m.rotation.x = shape.startsWith("roof") || shape === "sloped_wall" ? -0.45 : 0;
      g.add(m);
      break;
    }
    case "dome": {
      g.add(box(0.7, 0.35, 0.7, color || 0xe0d8d0, 0, 0.4, 0));
      g.add(box(0.45, 0.25, 0.45, color || 0xe0d8d0, 0, 0.65, 0));
      g.add(box(0.2, 0.15, 0.2, color || 0xe0d8d0, 0, 0.82, 0));
      break;
    }
    case "balcony": {
      g.add(box(0.95, 0.1, 0.55, wood, 0, 0.5, 0.1));
      g.add(box(0.08, 0.4, 0.08, dark, -0.4, 0.7, 0.3));
      g.add(box(0.08, 0.4, 0.08, dark, 0.4, 0.7, 0.3));
      g.add(box(0.9, 0.08, 0.08, dark, 0, 0.88, 0.3));
      break;
    }
    case "window_shutter": {
      g.add(box(0.35, 0.7, 0.06, wood, -0.25, 0.5, 0.35));
      g.add(box(0.35, 0.7, 0.06, wood, 0.25, 0.5, 0.35));
      break;
    }
    case "railing": {
      g.add(box(0.08, 0.55, 0.08, wood, -0.4, 0.35, 0.35));
      g.add(box(0.08, 0.55, 0.08, wood, 0, 0.35, 0.35));
      g.add(box(0.08, 0.55, 0.08, wood, 0.4, 0.35, 0.35));
      g.add(box(0.9, 0.08, 0.08, wood, 0, 0.6, 0.35));
      break;
    }
    case "chimney": {
      g.add(box(0.45, 0.95, 0.45, color || 0xa85840, 0, 0.48, 0));
      g.add(box(0.55, 0.1, 0.55, dark, 0, 0.95, 0));
      break;
    }
    case "gutter": {
      g.add(box(0.95, 0.1, 0.18, color || metal, 0, 0.85, 0.35));
      break;
    }
    case "facade_panel": {
      g.add(box(0.9, 0.9, 0.12, color || 0xe0d8d0, 0, 0.48, 0.35));
      g.add(box(0.7, 0.08, 0.04, dark, 0, 0.7, 0.42));
      g.add(box(0.7, 0.08, 0.04, dark, 0, 0.3, 0.42));
      break;
    }

    // —— Vegetation ——
    case "tree": {
      g.add(box(0.18, 0.7, 0.18, 0x6a4a28, 0, 0.35, 0));
      g.add(box(0.55, 0.45, 0.55, color || 0x3f6b4a, 0, 0.85, 0));
      g.add(box(0.4, 0.35, 0.4, color || 0x3f6b4a, 0, 1.1, 0));
      break;
    }
    case "bush":
    case "fern":
    case "tall_grass":
    case "reed":
    case "cattail":
    case "flower_patch":
    case "pine_needles": {
      g.add(box(0.55, 0.4, 0.55, color || 0x4a7a40, 0, 0.25, 0));
      g.add(box(0.35, 0.35, 0.35, color || 0x3a6a38, -0.15, 0.4, 0.1));
      g.add(box(0.3, 0.3, 0.3, color || 0x5a8a48, 0.15, 0.38, -0.1));
      break;
    }
    case "vine":
    case "hanging_root":
    case "hanging_moss": {
      g.add(box(0.08, 0.85, 0.08, color || 0x2f6a38, -0.15, 0.5, 0.35));
      g.add(box(0.08, 0.7, 0.08, color || 0x2f6a38, 0.1, 0.55, 0.35));
      g.add(box(0.08, 0.55, 0.08, color || 0x2f6a38, 0.25, 0.6, 0.3));
      break;
    }
    case "fallen_tree":
    case "driftwood":
    case "dead_branch":
    case "moss_log": {
      g.add(box(0.95, 0.22, 0.22, color || 0x6a4a28, 0, 0.15, 0));
      break;
    }
    case "tree_stump": {
      g.add(box(0.45, 0.35, 0.45, color || 0x6a4a28, 0, 0.18, 0));
      g.add(box(0.5, 0.06, 0.5, 0x8a6a40, 0, 0.38, 0));
      break;
    }
    case "mushroom_cap":
    case "mushroom_stalk": {
      g.add(box(0.18, 0.35, 0.18, 0xd8cbb5, 0, 0.2, 0));
      g.add(box(0.5, 0.18, 0.5, color || 0xc85040, 0, 0.42, 0));
      break;
    }
    case "lily_pad": {
      g.add(box(0.7, 0.04, 0.7, color || 0x3a7a40, 0, 0.04, 0));
      break;
    }

    // —— Cave props ——
    case "stalactite": {
      g.add(box(0.25, 0.55, 0.25, color || 0xb0a890, 0, 0.7, 0));
      g.add(box(0.12, 0.35, 0.12, color || 0xb0a890, 0, 0.35, 0));
      break;
    }
    case "stalagmite": {
      g.add(box(0.28, 0.45, 0.28, color || 0xa89880, 0, 0.22, 0));
      g.add(box(0.14, 0.35, 0.14, color || 0xa89880, 0, 0.55, 0));
      break;
    }
    case "crystal_cluster": {
      g.add(box(0.12, 0.55, 0.12, color || 0xa080e0, -0.15, 0.3, 0, { emissive: 0x402080, emissiveIntensity: 0.4 }));
      g.add(box(0.1, 0.7, 0.1, color || 0xa080e0, 0.1, 0.35, 0.1, { emissive: 0x402080, emissiveIntensity: 0.5 }));
      g.add(box(0.14, 0.4, 0.14, color || 0xa080e0, 0.05, 0.22, -0.15, { emissive: 0x402080, emissiveIntensity: 0.35 }));
      break;
    }
    case "ruin_pillar": {
      g.add(box(0.4, 0.95, 0.4, color || 0x7a7060, 0, 0.48, 0));
      g.add(box(0.5, 0.1, 0.5, dark, 0, 0.08, 0));
      break;
    }

    // —— Decor / storytelling ——
    case "book_stack":
    case "scroll_pile": {
      g.add(box(0.35, 0.08, 0.28, 0xa83828, 0, 0.1, 0));
      g.add(box(0.32, 0.08, 0.26, 0x2f4f8e, 0.05, 0.18, 0.02));
      g.add(box(0.3, 0.08, 0.24, 0x3f6b4a, -0.04, 0.26, -0.02));
      break;
    }
    case "wall_map": {
      g.add(box(0.7, 0.55, 0.04, color || 0xc8b890, 0, 0.55, 0.4));
      g.add(box(0.08, 0.08, 0.06, dark, -0.3, 0.75, 0.42));
      g.add(box(0.08, 0.08, 0.06, dark, 0.3, 0.75, 0.42));
      break;
    }
    case "globe": {
      g.add(box(0.12, 0.25, 0.12, wood, 0, 0.15, 0));
      g.add(box(0.35, 0.35, 0.35, 0x3a6aaa, 0, 0.45, 0));
      break;
    }
    case "hammer_prop": {
      g.add(box(0.08, 0.55, 0.08, wood, 0, 0.3, 0));
      g.add(box(0.28, 0.12, 0.16, metal, 0, 0.55, 0));
      break;
    }
    case "toolbox": {
      g.add(box(0.55, 0.3, 0.35, metal, 0, 0.2, 0));
      g.add(box(0.2, 0.08, 0.08, dark, 0, 0.38, 0));
      break;
    }
    case "broken_chair": {
      g.add(box(0.45, 0.08, 0.45, wood, 0, 0.35, 0));
      g.add(box(0.08, 0.35, 0.08, dark, -0.15, 0.18, -0.15));
      g.add(box(0.08, 0.2, 0.08, dark, 0.15, 0.12, 0.15));
      break;
    }
    case "rubble":
    case "debris_pile": {
      g.add(box(0.35, 0.2, 0.3, color || 0x7a766e, -0.15, 0.1, 0));
      g.add(box(0.28, 0.18, 0.25, dark, 0.2, 0.1, 0.1));
      g.add(box(0.22, 0.15, 0.22, color || 0x6a6660, 0, 0.2, -0.15));
      break;
    }
    case "artifact": {
      g.add(box(0.2, 0.35, 0.2, color || 0xd4a017, 0, 0.25, 0, { emissive: 0x664008, emissiveIntensity: 0.35 }));
      break;
    }
    case "relic_statue": {
      g.add(box(0.35, 0.2, 0.35, color || 0xe0d8d0, 0, 0.1, 0));
      g.add(box(0.25, 0.5, 0.2, color || 0xe0d8d0, 0, 0.45, 0));
      g.add(box(0.2, 0.2, 0.2, color || 0xe0d8d0, 0, 0.75, 0));
      break;
    }
    case "pedestal": {
      g.add(box(0.55, 0.15, 0.55, color || 0xe0d8d0, 0, 0.08, 0));
      g.add(box(0.35, 0.55, 0.35, color || 0xe0d8d0, 0, 0.4, 0));
      g.add(box(0.5, 0.1, 0.5, color || 0xe0d8d0, 0, 0.7, 0));
      break;
    }

    default: {
      // Generic prop from unknown shape — still readable as a placeable
      g.add(box(0.55, 0.55, 0.55, wood, 0, 0.3, 0));
      g.add(box(0.35, 0.12, 0.35, dark, 0, 0.6, 0));
    }
  }

  return g;
}
