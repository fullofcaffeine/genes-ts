import { strictEqual } from "node:assert";
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readFileSync,
  readdirSync
} from "node:fs";
import path from "node:path";
import { deflateSync, inflateSync } from "node:zlib";

export type DecodedPng = {
  readonly width: number;
  readonly height: number;
  readonly rgba: Uint8Array;
};

export type VisualComparisonResult = {
  readonly name: string;
  readonly width: number;
  readonly height: number;
  readonly diffPixels: number;
  readonly totalPixels: number;
  readonly diffRatio: number;
};

export type VisualComparisonOptions = {
  readonly channelThreshold: number;
  readonly maxDiffRatio: number;
  readonly label: string;
};

export const REVIEWED_VISUAL_NAMES = [
  "desktop-empty.png",
  "desktop-ledger.png",
  "desktop-detail.png",
  "mobile-ledger.png"
] as const;

const PNG_SIGNATURE = Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]);

function paethPredictor(a: number, b: number, c: number): number {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

export function decodePng(buffer: Buffer, label: string): DecodedPng {
  if (buffer.length < 33 || !buffer.subarray(0, 8).equals(PNG_SIGNATURE)) {
    throw new Error(`Invalid PNG signature for ${label}`);
  }

  let width = 0;
  let height = 0;
  let bitDepth = 0;
  let colorType = 0;
  let sawIhdr = false;
  let sawIend = false;
  const idatChunks: Buffer[] = [];

  let offset = 8;
  while (offset + 8 <= buffer.length) {
    const length = buffer.readUInt32BE(offset);
    const type = buffer.toString("ascii", offset + 4, offset + 8);
    const dataStart = offset + 8;
    const dataEnd = dataStart + length;
    if (dataEnd + 4 > buffer.length) {
      throw new Error(`Truncated PNG chunk ${type} in ${label}`);
    }

    if (type === "IHDR") {
      if (length !== 13) {
        throw new Error(`Invalid IHDR length ${length} in ${label}`);
      }
      width = buffer.readUInt32BE(dataStart);
      height = buffer.readUInt32BE(dataStart + 4);
      bitDepth = buffer[dataStart + 8] ?? 0;
      colorType = buffer[dataStart + 9] ?? 0;
      const compression = buffer[dataStart + 10] ?? 0;
      const filter = buffer[dataStart + 11] ?? 0;
      const interlace = buffer[dataStart + 12] ?? 0;
      if (bitDepth !== 8 || (colorType !== 2 && colorType !== 6)
        || compression !== 0 || filter !== 0 || interlace !== 0) {
        throw new Error(
          `Unsupported PNG format in ${label} `
            + `(bitDepth=${bitDepth}, colorType=${colorType}, interlace=${interlace})`
        );
      }
      sawIhdr = true;
    } else if (type === "IDAT") {
      idatChunks.push(buffer.subarray(dataStart, dataEnd));
    } else if (type === "IEND") {
      sawIend = true;
      break;
    }

    offset = dataEnd + 4;
  }

  if (!sawIhdr || !sawIend || width <= 0 || height <= 0 || idatChunks.length === 0) {
    throw new Error(`Incomplete PNG image in ${label}`);
  }

  const bpp = colorType === 6 ? 4 : 3;
  const rowBytes = width * bpp;
  const inflated = inflateSync(Buffer.concat(idatChunks));
  const expectedLength = height * (rowBytes + 1);
  if (inflated.length !== expectedLength) {
    throw new Error(
      `Unexpected inflated PNG size for ${label}: got ${inflated.length}, expected ${expectedLength}`
    );
  }

  const raw = new Uint8Array(height * rowBytes);
  for (let y = 0; y < height; y++) {
    const srcRowStart = y * (rowBytes + 1);
    const filterType = inflated[srcRowStart] ?? 0;
    const dstRowStart = y * rowBytes;

    for (let x = 0; x < rowBytes; x++) {
      const value = inflated[srcRowStart + 1 + x] ?? 0;
      const left = x >= bpp ? (raw[dstRowStart + x - bpp] ?? 0) : 0;
      const up = y > 0 ? (raw[dstRowStart - rowBytes + x] ?? 0) : 0;
      const upLeft = y > 0 && x >= bpp ? (raw[dstRowStart - rowBytes + x - bpp] ?? 0) : 0;

      let recon: number;
      switch (filterType) {
        case 0:
          recon = value;
          break;
        case 1:
          recon = (value + left) & 0xff;
          break;
        case 2:
          recon = (value + up) & 0xff;
          break;
        case 3:
          recon = (value + ((left + up) >> 1)) & 0xff;
          break;
        case 4:
          recon = (value + paethPredictor(left, up, upLeft)) & 0xff;
          break;
        default:
          throw new Error(`Unsupported PNG filter ${filterType} in ${label}`);
      }
      raw[dstRowStart + x] = recon;
    }
  }

  if (bpp === 4) {
    return { width, height, rgba: raw };
  }

  const rgba = new Uint8Array(width * height * 4);
  for (let i = 0, j = 0; i < raw.length; i += 3, j += 4) {
    rgba[j] = raw[i] ?? 0;
    rgba[j + 1] = raw[i + 1] ?? 0;
    rgba[j + 2] = raw[i + 2] ?? 0;
    rgba[j + 3] = 255;
  }
  return { width, height, rgba };
}

export function comparePngBuffers(
  actualBuffer: Buffer,
  expectedBuffer: Buffer,
  name: string,
  options: VisualComparisonOptions
): VisualComparisonResult {
  const actual = decodePng(actualBuffer, `${options.label}:${name}:actual`);
  const expected = decodePng(expectedBuffer, `${options.label}:${name}:expected`);
  if (actual.width !== expected.width || actual.height !== expected.height) {
    throw new Error(
      `Visual mismatch (${options.label}) for ${name}: dimensions `
        + `${actual.width}x${actual.height} != expected ${expected.width}x${expected.height}`
    );
  }

  const totalPixels = actual.width * actual.height;
  let diffPixels = 0;
  for (let i = 0; i < actual.rgba.length; i += 4) {
    const dr = Math.abs((actual.rgba[i] ?? 0) - (expected.rgba[i] ?? 0));
    const dg = Math.abs((actual.rgba[i + 1] ?? 0) - (expected.rgba[i + 1] ?? 0));
    const db = Math.abs((actual.rgba[i + 2] ?? 0) - (expected.rgba[i + 2] ?? 0));
    const da = Math.abs((actual.rgba[i + 3] ?? 0) - (expected.rgba[i + 3] ?? 0));
    if (Math.max(dr, dg, db, da) > options.channelThreshold) {
      diffPixels++;
    }
  }

  const diffRatio = totalPixels === 0 ? 0 : diffPixels / totalPixels;
  if (diffRatio > options.maxDiffRatio) {
    throw new Error(
      `Visual mismatch (${options.label}) for ${name}: ${diffPixels}/${totalPixels} pixels `
        + `(${(diffRatio * 100).toFixed(3)}%) exceeded limit ${(options.maxDiffRatio * 100).toFixed(3)}% `
        + `(channelThreshold=${options.channelThreshold})`
    );
  }

  return {
    name,
    width: actual.width,
    height: actual.height,
    diffPixels,
    totalPixels,
    diffRatio
  };
}

function encodeSyntheticRgbaPng(width: number, height: number, rgba: Uint8Array): Buffer {
  function crc32(data: Buffer): number {
    let crc = 0xffffffff;
    for (let i = 0; i < data.length; i++) {
      crc ^= data[i] ?? 0;
      for (let bit = 0; bit < 8; bit++) {
        crc = (crc & 1) !== 0 ? ((crc >>> 1) ^ 0xedb88320) : (crc >>> 1);
      }
    }
    return (crc ^ 0xffffffff) >>> 0;
  }

  function chunk(type: string, data: Buffer): Buffer {
    const header = Buffer.alloc(8);
    header.writeUInt32BE(data.length, 0);
    header.write(type, 4, 4, "ascii");
    const crcBuf = Buffer.alloc(4);
    crcBuf.writeUInt32BE(crc32(Buffer.concat([header.subarray(4), data])), 0);
    return Buffer.concat([header, data, crcBuf]);
  }

  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(width, 0);
  ihdr.writeUInt32BE(height, 4);
  ihdr[8] = 8;
  ihdr[9] = 6;
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const rowStride = width * 4;
  const raw = Buffer.alloc(height * (rowStride + 1));
  for (let y = 0; y < height; y++) {
    raw[y * (rowStride + 1)] = 0;
    raw.set(rgba.subarray(y * rowStride, (y + 1) * rowStride), y * (rowStride + 1) + 1);
  }

  return Buffer.concat([
    PNG_SIGNATURE,
    chunk("IHDR", ihdr),
    chunk("IDAT", deflateSync(raw)),
    chunk("IEND", Buffer.alloc(0))
  ]);
}

/**
 * Self-check proving the PNG comparator rejects pixel and dimension drift.
 */
export function assertVisualComparatorSensitivity(): void {
  const basePixels = new Uint8Array(4 * 4 * 4).fill(200);
  const changedPixels = new Uint8Array(basePixels);
  changedPixels[0] = 40;
  const smallPixels = new Uint8Array(2 * 2 * 4).fill(200);

  const basePng = encodeSyntheticRgbaPng(4, 4, basePixels);
  const changedPng = encodeSyntheticRgbaPng(4, 4, changedPixels);
  const smallPng = encodeSyntheticRgbaPng(2, 2, smallPixels);

  const exact = comparePngBuffers(basePng, basePng, "sensitivity-exact.png", {
    channelThreshold: 0,
    maxDiffRatio: 0,
    label: "sensitivity"
  });
  strictEqual(exact.diffPixels, 0);

  let pixelRejected = false;
  try {
    comparePngBuffers(changedPng, basePng, "sensitivity-pixel.png", {
      channelThreshold: 0,
      maxDiffRatio: 0,
      label: "sensitivity"
    });
  } catch {
    pixelRejected = true;
  }
  if (!pixelRejected) {
    throw new Error("Visual comparator sensitivity check failed to reject a mutated pixel");
  }

  let crossOsBudgetRejected = false;
  try {
    // 1 mutated pixel out of 16 (6.25%) must still fail under the cross-OS baseline budget (5.5%).
    comparePngBuffers(changedPng, basePng, "sensitivity-budget.png", {
      channelThreshold: 28,
      maxDiffRatio: 0.055,
      label: "sensitivity"
    });
  } catch {
    crossOsBudgetRejected = true;
  }
  if (!crossOsBudgetRejected) {
    throw new Error("Visual comparator sensitivity check failed to reject 6.25% drift under cross-OS budget");
  }

  let sizeRejected = false;
  try {
    comparePngBuffers(smallPng, basePng, "sensitivity-size.png", {
      channelThreshold: 28,
      maxDiffRatio: 0.055,
      label: "sensitivity"
    });
  } catch {
    sizeRejected = true;
  }
  if (!sizeRejected) {
    throw new Error("Visual comparator sensitivity check failed to reject mismatched dimensions");
  }
}

export function verifyVisualDirectory(
  actualDir: string,
  expectedDir: string,
  options: VisualComparisonOptions & { readonly updateBaselines?: boolean }
): VisualComparisonResult[] {
  const actualFiles = readdirSync(actualDir).filter((file) => file.endsWith(".png")).sort();
  const expectedFiles = [...REVIEWED_VISUAL_NAMES].sort();
  if (JSON.stringify(actualFiles) !== JSON.stringify(expectedFiles)) {
    throw new Error(
      `Captured Todoapp screenshots drifted (${options.label}): `
        + `got [${actualFiles.join(", ")}], expected [${expectedFiles.join(", ")}]`
    );
  }

  if (options.updateBaselines) {
    mkdirSync(expectedDir, { recursive: true });
    for (const name of REVIEWED_VISUAL_NAMES) {
      copyFileSync(path.join(actualDir, name), path.join(expectedDir, name));
    }
  }

  const results: VisualComparisonResult[] = [];
  for (const name of REVIEWED_VISUAL_NAMES) {
    const actualPath = path.join(actualDir, name);
    const expectedPath = path.join(expectedDir, name);
    if (!existsSync(expectedPath)) {
      throw new Error(
        `Missing reviewed visual baseline ${expectedPath}. `
          + "Run UPDATE_VISUAL_BASELINES=1 yarn test:todoapp --profile ts --playwright to create reviewed baselines."
      );
    }
    results.push(
      comparePngBuffers(
        readFileSync(actualPath),
        readFileSync(expectedPath),
        name,
        options
      )
    );
  }
  return results;
}
