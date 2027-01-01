import {
  Box3,
  DataTexture,
  DataUtils,
  Float32BufferAttribute,
  FloatType,
  InstancedBufferGeometry,
  Matrix3,
  Matrix4,
  Mesh,
  Quaternion,
  RedFormat,
  RGBAFormat,
  ShaderMaterial,
  Sphere,
  Vector2,
  Vector3,
} from "three";

const fields = [
  "x",
  "y",
  "z",
  "f_dc_0",
  "f_dc_1",
  "f_dc_2",
  "opacity",
  "scale_0",
  "scale_1",
  "scale_2",
  "rot_0",
  "rot_1",
  "rot_2",
  "rot_3",
];
const sh0 = 1 / Math.sqrt(4 * Math.PI);

export function gaussianSplats(buffer, { lines, offset }) {
  const vertex = lines.findIndex((line) => /^element\s+vertex\s/.test(line));
  if (vertex < 0) return null;
  const properties = [];
  for (let i = vertex + 1; i < lines.length; i++) {
    if (lines[i].startsWith("element")) break;
    if (lines[i].startsWith("property")) properties.push(lines[i].split(/\s+/, 3));
  }
  const names = properties.map((property) => property[2]);
  if (!names.includes("f_dc_0") || !names.includes("scale_0")) return null;
  const count = Number(lines[vertex].split(/\s+/)[2]);
  if (!Number.isInteger(count) || count <= 0 || count > 1_000_000) {
    throw new Error("Gaussian previews require between 1 and 1 million splats.");
  }
  if (
    lines[0] !== "ply" ||
    !lines.some((line) => /^format\s+binary_little_endian\s+1\.0$/.test(line)) ||
    lines.slice(0, vertex).some((line) => line.startsWith("element"))
  ) {
    throw new Error("Gaussian splats require binary little-endian PLY with vertices first.");
  }
  // NeuralCG stores half-float bits in PLY uint16 properties.
  const half = lines.includes("comment Created by Adobe NeuralCG") && properties[0][1] === "uint16";
  const types = half ? ["uint16"] : ["float", "float32"];
  const bytes = half ? 2 : 4;
  const stride = properties.length * bytes;
  const offsets = fields.map((name) => names.indexOf(name) * bytes);
  if (
    offsets.includes(-bytes) ||
    new Set(names).size !== names.length ||
    properties.some(([, type]) => !types.includes(type))
  ) {
    throw new Error("This Gaussian PLY has missing or unsupported vertex properties.");
  }
  if (offset + count * stride > buffer.byteLength)
    throw new Error("The Gaussian PLY data is incomplete.");

  // Four texels per splat, with a separate single-channel texture for draw order.
  const width = Math.min(count, 512);
  const height = Math.ceil(count / width);
  const data = new Float32Array(width * height * 16);
  const source = new DataView(buffer);
  const values = new Float32Array(fields.length);
  const center = new Vector3(),
    scale = new Vector3(),
    extent = new Vector3();
  const rotation = new Quaternion(),
    axes = new Matrix4(),
    covariance = new Matrix3(),
    transpose = new Matrix3();
  const box = new Box3();
  for (let i = 0; i < count; i++) {
    for (let k = 0; k < fields.length; k++) {
      const index = offset + i * stride + offsets[k];
      values[k] = half
        ? DataUtils.fromHalfFloat(source.getUint16(index, true))
        : source.getFloat32(index, true);
      if (!Number.isFinite(values[k]))
        throw new Error("This Gaussian PLY contains non-finite values.");
    }
    center.fromArray(values);
    scale.set(Math.exp(values[7]), Math.exp(values[8]), Math.exp(values[9]));
    rotation.set(values[11], values[12], values[13], values[10]);
    // Leave headroom for camera-space dot products and squared scales in float textures.
    if (
      center.lengthSq() > 1e36 ||
      rotation.lengthSq() === 0 ||
      scale.lengthSq() > 1e36 ||
      Math.min(scale.x, scale.y, scale.z) <= 0
    ) {
      throw new Error("This Gaussian PLY contains invalid positions, scales or rotations.");
    }
    // Sigma = R S Sᵀ Rᵀ. Keep the six independent matrix entries.
    axes.makeRotationFromQuaternion(rotation.normalize()).scale(scale);
    covariance.setFromMatrix4(axes);
    covariance.multiply(transpose.copy(covariance).transpose());
    const m = covariance.elements;
    extent.set(Math.sqrt(m[0]), Math.sqrt(m[4]), Math.sqrt(m[8])).multiplyScalar(3);
    const base = i * 16;
    center.toArray(data, base);
    data[base + 3] = 3 * Math.max(scale.x, scale.y, scale.z);
    box.expandByPoint(center.sub(extent));
    box.expandByPoint(center.addScaledVector(extent, 2));
    for (let channel = 0; channel < 3; channel++) {
      data[base + 4 + channel] = Math.max(0, Math.min(1, 0.5 + sh0 * values[3 + channel]));
    }
    data[base + 7] = 1 / (1 + Math.exp(-values[6]));
    data[base + 8] = m[0];
    data[base + 9] = m[1];
    data[base + 10] = m[2];
    data[base + 12] = m[4];
    data[base + 13] = m[5];
    data[base + 14] = m[8];
  }

  const geometry = new InstancedBufferGeometry();
  geometry.setAttribute(
    "position",
    new Float32BufferAttribute([-1, -1, 0, 1, -1, 0, 1, 1, 0, -1, 1, 0], 3),
  );
  geometry.setIndex([0, 1, 2, 0, 2, 3]);
  geometry.instanceCount = count;
  geometry.boundingBox = box;
  // The corners of the enclosing box can be far outside an irregular scan.
  const sphere = new Sphere(box.getCenter(new Vector3()), 0);
  for (let base = 0; base < count * 16; base += 16) {
    const reach = center.fromArray(data, base).distanceTo(sphere.center) + data[base + 3];
    sphere.radius = Math.max(sphere.radius, reach);
  }
  geometry.boundingSphere = sphere;
  const splats = new DataTexture(data, width * 4, height, RGBAFormat, FloatType);
  splats.needsUpdate = true;
  const order = new DataTexture(
    new Float32Array(width * height),
    width,
    height,
    RedFormat,
    FloatType,
  );
  const viewport = new Vector2();
  const material = new ShaderMaterial({
    uniforms: { splats: { value: splats }, order: { value: order }, viewport: { value: viewport } },
    transparent: true,
    depthWrite: false,
    toneMapped: false,
    vertexShader,
    fragmentShader,
  });
  const sort = depthSorter(count, data, order);
  material.onBeforeRender = (renderer, _scene, _camera, _geometry, object) => {
    renderer.getDrawingBufferSize(viewport);
    sort(object.modelViewMatrix.elements);
  };
  material.addEventListener("dispose", () => {
    splats.dispose();
    order.dispose();
  });
  const object = new Mesh(geometry, material);
  if (lines.includes("comment Z-axis up")) object.rotation.x = -Math.PI / 2;
  object.updateMatrixWorld(true);
  return object;
}

// Bin camera-space z back-to-front. Translation and zoom preserve this order.
function depthSorter(count, data, order) {
  const direction = new Vector3(),
    previous = new Vector3();
  const depths = new Float32Array(count),
    bins = new Uint32Array(65536);
  return (matrix) => {
    direction.set(matrix[2], matrix[6], matrix[10]).normalize();
    if (direction.distanceToSquared(previous) < 1e-12) return;
    previous.copy(direction);
    let min = Infinity,
      max = -Infinity;
    for (let i = 0; i < count; i++) {
      const base = i * 16;
      depths[i] =
        data[base] * direction.x + data[base + 1] * direction.y + data[base + 2] * direction.z;
      min = Math.min(min, depths[i]);
      max = Math.max(max, depths[i]);
    }
    bins.fill(0);
    const scale = max > min ? (bins.length - 1) / (max - min) : 0;
    for (let i = 0; i < count; i++) {
      depths[i] = Math.floor((depths[i] - min) * scale);
      bins[depths[i]]++;
    }
    let start = 0;
    for (let i = 0; i < bins.length; i++) {
      const size = bins[i];
      bins[i] = start;
      start += size;
    }
    const indices = order.image.data;
    for (let i = 0; i < count; i++) indices[bins[depths[i]]++] = i;
    order.needsUpdate = true;
  };
}

const vertexShader = `
  uniform highp sampler2D splats;
  uniform highp sampler2D order;
  uniform vec2 viewport;
  varying vec2 offset;
  varying vec4 tint;
  void main() {
    int width = textureSize(order, 0).x;
    ivec2 lookup = ivec2(gl_InstanceID % width, gl_InstanceID / width);
    int index = int(texelFetch(order, lookup, 0).r);
    ivec2 base = ivec2(4 * (index % width), index / width);
    vec3 center = texelFetch(splats, base, 0).xyz;
    tint = texelFetch(splats, base + ivec2(1, 0), 0);
    vec4 view = modelViewMatrix * vec4(center, 1.0);
    vec4 clip = projectionMatrix * view;
    if (clip.w <= 0.0 || abs(clip.z) > clip.w || tint.a < 1.0/255.0) {
      gl_Position = vec4(2.0, 2.0, 2.0, 1.0);
      return;
    }
    vec3 p = texelFetch(splats, base + ivec2(2, 0), 0).xyz;
    vec3 q = texelFetch(splats, base + ivec2(3, 0), 0).xyz;
    mat3 sigma = mat3(p, p.y, q.xy, p.z, q.yz);

    // Project covariance through the perspective Jacobian in framebuffer pixels.
    vec2 focal = 0.5 * viewport * vec2(projectionMatrix[0][0], projectionMatrix[1][1]);
    mat3 inverseAxes = transpose(mat3(modelViewMatrix));
    vec3 u = inverseAxes * vec3(1.0, 0.0, -view.x / view.z) * (focal.x / clip.w);
    vec3 v = inverseAxes * vec3(0.0, 1.0, -view.y / view.z) * (focal.y / clip.w);
    float a = dot(u, sigma * u) + 0.3;
    float b = dot(u, sigma * v);
    float c = dot(v, sigma * v) + 0.3;
    float mean = 0.5 * (a + c);
    float spread = length(vec2(0.5 * (a - c), b));
    float angle = spread > 0.00001 ? 0.5 * atan(2.0 * b, a - c) : 0.0;
    vec2 axis = vec2(cos(angle), sin(angle));
    offset = 3.0 * position.xy;
    vec2 radii = sqrt(max(vec2(0.3), vec2(mean + spread, mean - spread)));
    vec2 pixels = mat2(axis, vec2(-axis.y, axis.x)) * (offset * radii);
    gl_Position = vec4(clip.xy + 2.0 * clip.w * pixels / viewport, clip.zw);
  }
`;

const fragmentShader = `
  varying vec2 offset;
  varying vec4 tint;
  void main() {
    float r2 = dot(offset, offset);
    float alpha = tint.a * exp(-0.5 * r2);
    if (r2 > 9.0 || alpha < 1.0/255.0) discard;
    gl_FragColor = vec4(tint.rgb, alpha);
  }
`;
