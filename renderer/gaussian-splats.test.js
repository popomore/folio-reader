import test from "node:test";
import assert from "node:assert/strict";
import { Box3, DataUtils, Vector3 } from "three";
import { parseModel } from "./model-loader.js";

const fields = [
  "x",
  "y",
  "z",
  "nx",
  "ny",
  "nz",
  "f_dc_0",
  "f_dc_1",
  "f_dc_2",
  "f_rest_0",
  "opacity",
  "scale_0",
  "scale_1",
  "scale_2",
  "rot_0",
  "rot_1",
  "rot_2",
  "rot_3",
];

function ply(
  rows,
  { names = fields, half = false, count = rows.length, format = "binary_little_endian" } = {},
) {
  const header = new TextEncoder().encode(
    [
      "ply",
      `format ${format} 1.0`,
      ...(half ? ["comment Created by Adobe NeuralCG", "comment Z-axis up"] : []),
      `element vertex ${count}`,
      ...names.map((name) => `property ${half ? "uint16" : "float"} ${name}`),
      "end_header",
      "",
    ].join(half ? "\r\n" : "\n"),
  );
  const buffer = new ArrayBuffer(header.length + rows.length * names.length * (half ? 2 : 4));
  new Uint8Array(buffer).set(header);
  const view = new DataView(buffer);
  let offset = header.length;
  for (const row of rows) {
    for (const name of names) {
      const value = row[name] ?? (name === "rot_0" ? 1 : 0);
      if (half) view.setUint16(offset, DataUtils.toHalfFloat(value), true);
      else view.setFloat32(offset, value, true);
      offset += half ? 2 : 4;
    }
  }
  return buffer;
}

const parse = (buffer) => parseModel(buffer, "cloud.ply", "folio-model://preview/files/");

test("Gaussian PLY keeps rotated covariance, base color, opacity and full bounds", async () => {
  const result = await parse(
    ply(
      [
        {
          x: 1,
          y: 2,
          z: 3,
          f_dc_0: 1,
          f_dc_1: -2,
          opacity: Math.log(3),
          scale_0: Math.log(2),
          scale_2: Math.log(0.5),
          rot_0: 2 * Math.cos(Math.PI / 8),
          rot_3: 2 * Math.sin(Math.PI / 8),
        },
      ],
      { names: fields.toReversed() },
    ),
  );
  const { material, geometry } = result.object;
  assert.equal(result.splats, 1);
  assert.equal(result.triangles, 0);
  assert.equal(geometry.instanceCount, 1);
  assert.ok(geometry.isInstancedBufferGeometry && material.isShaderMaterial);
  assert.ok(material.transparent && !material.depthWrite);
  const packed = material.uniforms.splats.value.image.data;
  assert.deepEqual(Array.from(packed.slice(0, 3)), [1, 2, 3]);
  assert.ok(Math.abs(packed[4] - 0.782095) < 1e-5);
  assert.deepEqual(Array.from(packed.slice(5, 8)), [0, 0.5, 0.75]);
  // Rotating the major axis 45 degrees introduces a nonzero XY cross term.
  assert.deepEqual(
    Array.from(packed.slice(8, 15), (v) => Number(v.toFixed(5))),
    [2.5, 1.5, 0, 0, 2.5, 0, 0.25],
  );
  const bounds = new Box3().setFromObject(result.object);
  assert.ok(bounds.getCenter(new Vector3()).distanceTo(new Vector3(1, 2, 3)) < 1e-5);
  assert.ok(Math.abs(bounds.max.x - (1 + 3 * Math.sqrt(2.5))) < 1e-5);
});

test("Gaussian draw order tracks camera rotation, reuses order for pan and releases both textures", async () => {
  const { object } = await parse(ply([{ z: 2 }, { z: -1 }, { z: 1 }]));
  const { material } = object;
  const { order, splats, viewport } = material.uniforms;
  const renderer = { getDrawingBufferSize: (size) => size.set(640, 480) };
  const draw = () => {
    material.onBeforeRender(renderer, null, null, object.geometry, object);
    return Array.from(order.value.image.data);
  };
  assert.deepEqual(draw(), [1, 2, 0]);
  assert.deepEqual(viewport.value.toArray(), [640, 480]);
  const version = order.value.version;
  object.modelViewMatrix.makeTranslation(1, 2, 3);
  assert.deepEqual(draw(), [1, 2, 0]);
  assert.equal(order.value.version, version);
  object.modelViewMatrix.makeRotationY(Math.PI);
  assert.deepEqual(draw(), [0, 2, 1]);
  let released = 0;
  for (const texture of [order.value, splats.value])
    texture.addEventListener("dispose", () => released++);
  material.dispose();
  assert.equal(released, 2);
});

test("NeuralCG uint16 records decode as half floats with Z up", async () => {
  const { object } = await parse(ply([{ x: -1, y: 2, z: 0.5 }], { half: true }));
  const center = new Box3().setFromObject(object).getCenter(new Vector3());
  assert.ok(center.distanceTo(new Vector3(-1, 0.5, -2)) < 1e-5);
});

test("ordinary binary PLY vertices remain a point cloud", async () => {
  const result = await parse(ply([{ x: 0 }, { x: 1 }], { names: ["x", "y", "z", "opacity"] }));
  assert.ok(result.object.isPoints);
  assert.equal(result.vertices, 2);
  assert.equal(result.splats, undefined);
});

test("rejects truncated, oversized, ambiguous or invalid Gaussian records", async () => {
  await assert.rejects(parse(ply([{}]).slice(0, -1)), /incomplete/);
  await assert.rejects(parse(ply([], { count: 1_000_001 })), /million/);
  await assert.rejects(parse(ply([{}], { format: "ascii" })), /little-endian/);
  await assert.rejects(parse(ply([{}], { names: fields.slice(0, -1) })), /properties/);
  await assert.rejects(parse(ply([{}], { names: [...fields, "x"] })), /properties/);
  await assert.rejects(parse(ply([{ x: Infinity }])), /non-finite/);
  await assert.rejects(parse(ply([{ z: 3e38 }])), /positions/);
  await assert.rejects(parse(ply([{ rot_0: 0 }])), /rotations/);
  await assert.rejects(parse(ply([{ scale_2: 100 }])), /scales/);
});
