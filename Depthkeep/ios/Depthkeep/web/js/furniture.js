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
    default: {
      g.add(box(0.6, 0.6, 0.6, wood, 0, 0.3, 0));
    }
  }

  return g;
}
