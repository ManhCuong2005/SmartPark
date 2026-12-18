/* Images stay in the browser. The pinned OCR runtime/model loads on first use. */
(() => {
  let ready;
  let worker;
  let scriptReady;
  let users = 0;
  function loadRuntime() {
    if (globalThis.Tesseract) return Promise.resolve();
    return scriptReady ??= new Promise((resolve, reject) => {
      const script = document.createElement('script');
      script.src = 'https://cdn.jsdelivr.net/npm/tesseract.js@6.0.1/dist/tesseract.min.js';
      script.onload = resolve;
      script.onerror = () => { scriptReady = null; script.remove(); reject(new Error('Không tải được bộ OCR. Kiểm tra kết nối mạng.')); };
      document.head.appendChild(script);
    });
  }
  async function ensureReady() {
    return ready ??= (async () => {
      await loadRuntime();
      worker = await Tesseract.createWorker('eng', 1, {
        workerPath: 'https://cdn.jsdelivr.net/npm/tesseract.js@6.0.1/dist/worker.min.js',
        corePath: 'https://cdn.jsdelivr.net/npm/tesseract.js-core@6.0.0',
        langPath: 'https://tessdata.projectnaptha.com/4.0.0',
      });
      await worker.setParameters({
        tessedit_char_whitelist: 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-.',
        tessedit_pageseg_mode: '6',
      });
    })().catch(async error => {
      if (worker) await worker.terminate();
      worker = null;
      ready = null;
      throw error;
    });
  }
  async function prepare() {
    users++;
    try { await ensureReady(); } catch (error) { users--; throw error; }
  }
  function inspectGuide(source) {
    const probe = document.createElement('canvas');
    probe.width = Math.min(640, source.width);
    probe.height = Math.round(source.height * probe.width / source.width);
    const ctx = probe.getContext('2d', {willReadFrequently: true});
    ctx.drawImage(source, 0, 0, probe.width, probe.height);
    const {data} = ctx.getImageData(0, 0, probe.width, probe.height);
    const width = probe.width, height = probe.height;
    let sum = 0, squares = 0, n = 0;
    for (let i = 0; i < data.length; i += 28) {
      const gray = .299 * data[i] + .587 * data[i + 1] + .114 * data[i + 2];
      sum += gray;
      squares += gray * gray;
      n++;
    }
    const mean = sum / n;
    const variance = squares / n - mean * mean;
    if (!n || mean < 18 || variance < 8) return null;
    // In shade a white plate can fall below the daytime brightness threshold.
    // Keep the plate brighter than its surroundings, even on a dark vehicle.
    const threshold = Math.min(155, Math.max(85, mean + Math.max(32, Math.sqrt(variance))));
    const mask = new Uint8Array(width * height);
    for (let i = 0; i < mask.length; i++) {
      const r = data[i * 4], g = data[i * 4 + 1], b = data[i * 4 + 2];
      // White and yellow plates. Dark lettering becomes holes in a bright region.
      mask[i] = (.299 * r + .587 * g + .114 * b > threshold &&
        (Math.max(r, g, b) - Math.min(r, g, b) < 95 || (r > 150 && g > 130 && b < g))) ? 1 : 0;
    }
    const queue = new Int32Array(mask.length), regions = [];
    for (let start = 0; start < mask.length; start++) {
      if (!mask[start]) continue;
      let head = 0, tail = 1, left = width, top = height, right = 0, bottom = 0;
      queue[0] = start; mask[start] = 0;
      while (head < tail) {
        const index = queue[head++], x = index % width, y = Math.floor(index / width);
        left = Math.min(left, x); right = Math.max(right, x);
        top = Math.min(top, y); bottom = Math.max(bottom, y);
        // Avoid allocating a neighbor array per bright pixel on the UI thread.
        if (x > 0 && mask[index - 1]) { mask[index - 1] = 0; queue[tail++] = index - 1; }
        if (x + 1 < width && mask[index + 1]) { mask[index + 1] = 0; queue[tail++] = index + 1; }
        if (y > 0 && mask[index - width]) { mask[index - width] = 0; queue[tail++] = index - width; }
        if (y + 1 < height && mask[index + width]) { mask[index + width] = 0; queue[tail++] = index + width; }
      }
      const regionWidth = right - left + 1, regionHeight = bottom - top + 1;
      const ratio = regionWidth / regionHeight, fill = tail / (regionWidth * regionHeight);
      if (regionWidth < width * .14 || regionHeight < height * .08 ||
          ratio < .78 || ratio > 7.5 || fill < .30 ||
          (regionWidth > width * .96 && regionHeight > height * .96)) continue;
      let slope = plateSlope(queue, tail, width, left, regionWidth, regionHeight);
      if (!slope) slope = pcaSlope(queue, tail, width);
      const side = ratio < 2.2 ? plateSlope(queue, tail, width, top, regionHeight, regionWidth, true) : 0;
      const padX = -regionWidth * .01, padY = -regionHeight * .01;
      regions.push({left: Math.max(0, (left - padX) / width), top: Math.max(0, (top - padY) / height),
        right: Math.min(1, (right + 1 + padX) / width), bottom: Math.min(1, (bottom + 1 + padY) / height),
        slope, side, gain: 155 / threshold, area: regionWidth * regionHeight});
    }
    // shortcut: bright-region proposals need calibration for plates merged into a bright car body; OCR falls back to the guide.
    return regions.sort((a, b) => b.area - a.area).slice(0, 4);
  }

  // Fallback orientation via 2nd central moments (PCA) when a plate is tilted > 18°
  // or partially overlapped at an edge (hand/bumper/glare).
  function pcaSlope(queue, count, stride) {
    if (count < 80) return 0;
    let mx = 0, my = 0;
    const step = count > 2000 ? Math.floor(count / 2000) : 1;
    let n = 0;
    for (let i = 0; i < count; i += step) {
      const idx = queue[i];
      mx += idx % stride;
      my += Math.floor(idx / stride);
      n++;
    }
    mx /= n; my /= n;
    let m20 = 0, m02 = 0, m11 = 0;
    for (let i = 0; i < count; i += step) {
      const idx = queue[i];
      const dx = (idx % stride) - mx, dy = Math.floor(idx / stride) - my;
      m20 += dx * dx; m02 += dy * dy; m11 += dx * dy;
    }
    const diff = m20 - m02;
    const disc = Math.sqrt(diff * diff + 4 * m11 * m11);
    const l1 = (m20 + m02 + disc) / 2, l2 = Math.max(1e-6, (m20 + m02 - disc) / 2);
    // Need a somewhat elongated rectangle (car or 2-row motorcycle plate ~1.35:1+)
    if (l1 / l2 < 1.35) return 0;
    const angle = 0.5 * Math.atan2(2 * m11, diff);
    if (Math.abs(angle) < 0.08 || Math.abs(angle) > 0.72) return 0;
    return Math.tan(angle);
  }

  // Fit both horizontal edges to the middle half of a bright component.
  // A sloping bumper or a reflection rarely has two parallel, straight edges.
  function plateSlope(queue, count, stride, left, width, height, vertical = false) {
    const start = left + Math.floor(width * .25), n = Math.floor(width * .5);
    if (n < 24) return 0;
    const top = new Int32Array(n).fill(0x7fffffff);
    const bottom = new Int32Array(n).fill(-1);
    for (let i = 0; i < count; i++) {
      const col = queue[i] % stride, row = Math.floor(queue[i] / stride);
      const x = (vertical ? row : col) - start;
      if (x < 0 || x >= n) continue;
      const y = vertical ? col : row;
      top[x] = Math.min(top[x], y);
      bottom[x] = Math.max(bottom[x], y);
    }
    const mid = (n - 1) / 2, variance = n * (n * n - 1) / 12;
    let a = 0, b = 0;
    for (let x = 0; x < n; x++) {
      if (bottom[x] < 0) return 0;
      a += (x - mid) * top[x];
      b += (x - mid) * bottom[x];
    }
    const slope = (a + b) / (2 * variance);
    if (Math.abs(a - b) / variance > .08 || Math.abs(slope) < .04 ||
        Math.abs(slope) > .78 || Math.abs(slope) * width > height * .95) return 0;
    return slope;
  }

  function binarize(canvas) {
    const ctx = canvas.getContext('2d', {willReadFrequently: true});
    const pixels = ctx.getImageData(0, 0, canvas.width, canvas.height);
    const width = canvas.width, height = canvas.height, stride = width + 1;
    const integral = new Float64Array(stride * (height + 1));
    const gray = new Uint8Array(width * height);
    for (let y = 0; y < height; y++) {
      let rowSum = 0;
      for (let x = 0; x < width; x++) {
        const i = y * width + x, p = i * 4;
        gray[i] = Math.round(.299 * pixels.data[p] + .587 * pixels.data[p + 1] + .114 * pixels.data[p + 2]);
        rowSum += gray[i];
        integral[(y + 1) * stride + x + 1] = integral[y * stride + x + 1] + rowSum;
      }
    }
    const radius = Math.max(16, Math.round(height * .08));
    for (let y = 0; y < height; y++) for (let x = 0; x < width; x++) {
      const left = Math.max(0, x - radius), right = Math.min(width, x + radius + 1);
      const top = Math.max(0, y - radius), bottom = Math.min(height, y + radius + 1);
      const localMean = (integral[bottom * stride + right] - integral[top * stride + right]
        - integral[bottom * stride + left] + integral[top * stride + left]) / ((right - left) * (bottom - top));
      const i = y * width + x, value = gray[i] < localMean - 12 ? 0 : 255;
      pixels.data[i * 4] = pixels.data[i * 4 + 1] = pixels.data[i * 4 + 2] = value;
    }
    ctx.putImageData(pixels, 0, 0);
  }

  function textLines(data, region, frame) {
    const fx = frame?.x ?? .1, fy = frame?.y ?? .25;
    const fw = frame?.w ?? .8, fh = frame?.h ?? .5;
    const minConf = frame?.fullFrame ? 40 : 70;
    const lines = [];
    for (const block of data.blocks ?? []) for (const paragraph of block.paragraphs ?? []) {
      for (const line of paragraph.lines ?? []) {
        if (line.confidence < minConf) continue;
        const b = line.bbox;
        const cx = region.width / 2, cy = region.height / 2;
        const dx = (b.x0 + b.x1) / 2 - cx, dy = (b.y0 + b.y1) / 2 - cy;
        const x = cx + dx * region.cos - dy * region.sin;
        const y = cy + dy * region.cos + dx * region.sin;
        const w = ((b.x1 - b.x0) * region.cos + (b.y1 - b.y0) * Math.abs(region.sin)) / 2;
        const h = ((b.y1 - b.y0) * region.cos + (b.x1 - b.x0) * Math.abs(region.sin)) / 2;
        const xScale = (region.right - region.left) * fw / region.width;
        const yScale = (region.bottom - region.top) * fh / region.height;
        lines.push({text: line.text,
          characterHeight: (b.y1 - b.y0) * yScale,
          left: fx + region.left * fw + (x - w) * xScale,
          top: fy + region.top * fh + (y - h) * yScale,
          right: fx + region.left * fw + (x + w) * xScale,
          bottom: fy + region.top * fh + (y + h) * yScale});
      }
    }
    return lines;
  }

  function repairPlateText(raw) {
    const clean = raw.toUpperCase().replace(/[^A-Z0-9]/g, '');
    if (/^\d{2}[A-Z]{1,2}\d{4,6}$/.test(clean)) return clean;
    if (clean.length < 7 || clean.length > 10) return clean;
    const toDigit = {O:'0',Q:'0',D:'0',I:'1',L:'1',Z:'2',S:'5',G:'6',B:'8'};
    const toLetter = {'0':'O','1':'I','2':'Z','5':'S','6':'G','8':'B'};
    const c = clean.split('');
    c[0] = toDigit[c[0]] ?? c[0];
    c[1] = toDigit[c[1]] ?? c[1];
    c[2] = toLetter[c[2]] ?? c[2];
    const tailStart = c.length >= 9 ? 4 : 3;
    for (let i = tailStart; i < c.length; i++) c[i] = toDigit[c[i]] ?? c[i];
    return c.join('');
  }

  function hasPlateText(lines) {
    const joined = lines.map(line => line.text).join('').replace(/[^A-Z0-9]/g, '');
    if (/\d{2}[A-Z]{1,2}\d{4,6}/.test(joined)) return true;
    return /^\d{2}[A-Z]{1,2}\d{4,6}$/.test(repairPlateText(joined));
  }

  // Motorcycle plates use tall, narrow lettering. Trim the frame and read each
  // row separately, then map its box back into the original camera coordinates.
  async function readRows(canvas, coordinates, slant, frame) {
    const {width, height} = canvas;
    const row = document.createElement('canvas');
    const targetW = 220, targetH = 50;
    row.width = targetW + 32; row.height = targetH + 28;
    const ctx = row.getContext('2d', {willReadFrequently: true});
    const lines = [];
    await worker.setParameters({tessedit_pageseg_mode: '7'});
    for (let i = 0; i < 2; i++) {
      const x = width * .075, y = height * (.07 + i * .43);
      const w = width * .85, h = height * .43;
      ctx.fillStyle = 'white'; ctx.fillRect(0, 0, row.width, row.height);
      // Rotation levels the rows but perspective can still tilt the strokes.
      const shear = slant * (targetW / w) / (targetH / h);
      ctx.save();
      ctx.transform(1, 0, -shear, 1, shear * row.height / 2, 0);
      ctx.drawImage(canvas, x, y, w, h, 16, 14, targetW, targetH);
      ctx.restore();
      const {data} = await worker.recognize(row, {}, {blocks: true});
      for (const block of data.blocks ?? []) for (const p of block.paragraphs ?? []) {
        for (const line of p.lines ?? []) {
          const b = line.bbox;
          const offset = shear * (b.y0 + b.y1 - row.height) / 2;
          for (const k of ['x0', 'x1']) b[k] = x + (b[k] + offset - 16) * w / targetW;
          for (const k of ['y0', 'y1']) b[k] = y + (b[k] - 14) * h / targetH;
        }
      }
      const found = textLines(data, coordinates, frame);
      if (found.length !== 1) return [];
      const text = found[0].text.replace(/[-.\s]/g, '');
      if (!(i === 0 ? /^\d{2}[A-Z]{1,2}\d?$/ : /^\d{4,5}$/).test(text)) return [];
      lines.push(found[0]);
    }
    return lines;
  }

  async function readRegion(source, region, still, frame) {
    const canvas = document.createElement('canvas');
    const sourceWidth = source.width * (region.right - region.left);
    const sourceHeight = source.height * (region.bottom - region.top);
    const scale = Math.min(2, 960 / sourceWidth);
    const border = 20;
    const contentWidth = Math.round(sourceWidth * scale), contentHeight = Math.round(sourceHeight * scale);
    canvas.width = contentWidth + border * 2; canvas.height = contentHeight + border * 2;
    const ctx = canvas.getContext('2d', {willReadFrequently: true});
    ctx.fillStyle = 'white'; ctx.fillRect(0, 0, canvas.width, canvas.height);
    const angle = Math.atan(region.slope ?? 0);
    const sin = Math.sin(angle), cos = Math.cos(angle);
    if (angle) {
      // Recover the upright width and height safely even for steeper tilt angles (up to ~40°).
      const cos2 = Math.cos(2 * angle);
      const rawW = cos2 > 0.25 ? (contentWidth * cos - contentHeight * Math.abs(sin)) / cos2 : contentWidth * 0.92;
      const rawH = cos2 > 0.25 ? (contentHeight * cos - contentWidth * Math.abs(sin)) / cos2 : contentHeight * 0.92;
      const w = Math.max(contentWidth * 0.45, Math.min(contentWidth, rawW));
      const h = Math.max(contentHeight * 0.45, Math.min(contentHeight, rawH));
      ctx.beginPath();
      ctx.rect((canvas.width - w) / 2, (canvas.height - h) / 2, w, h);
      ctx.clip();
      ctx.translate(canvas.width / 2, canvas.height / 2);
      ctx.rotate(-angle);
      ctx.translate(-canvas.width / 2, -canvas.height / 2);
    }
    if (region.gain > 1) ctx.filter = 'brightness(' + region.gain + ')';
    ctx.drawImage(source, source.width * region.left, source.height * region.top,
      sourceWidth, sourceHeight, border, border, contentWidth, contentHeight);
    const padX = border / contentWidth * (region.right - region.left);
    const padY = border / contentHeight * (region.bottom - region.top);
    const coordinates = {sin, cos, left: region.left - padX, top: region.top - padY,
      right: region.right + padX, bottom: region.bottom + padY, width: canvas.width, height: canvas.height};
    if ((still || frame?.fullFrame) && region.area && sourceWidth / sourceHeight < 2.2) {
      const rows = await readRows(canvas, coordinates, region.side + region.slope, frame);
      if (rows.length === 2) return rows;
    }
    await worker.setParameters({tessedit_pageseg_mode: '6'});
    let {data} = await worker.recognize(canvas, {}, {blocks: true});
    let lines = textLines(data, coordinates, frame);
    if (hasPlateText(lines)) return lines;
    binarize(canvas);
    ({data} = await worker.recognize(canvas, {}, {blocks: true}));
    lines = textLines(data, coordinates, frame);
    if (hasPlateText(lines)) return lines;
    await worker.setParameters({tessedit_pageseg_mode: '11'});
    ({data} = await worker.recognize(canvas, {}, {blocks: true}));
    return textLines(data, coordinates, frame);
  }

  // camera_web mirrors its preview with CSS. drawImage(video) already returns
  // the original pixels. Search both light DOM and flt-platform-view shadow roots.
  const lastFrames = new WeakMap();
  function collectLiveVideos(root = document, out = []) {
    for (const video of root.querySelectorAll('video')) {
      const tracks = video.srcObject?.getVideoTracks?.();
      if (tracks?.some(t => t.readyState === 'live')) out.push(video);
    }
    for (const el of root.querySelectorAll('flt-platform-view, *')) {
      if (el.shadowRoot) collectLiveVideos(el.shadowRoot, out);
    }
    return out;
  }

  async function readPreview(label, canvas, fullFrame = false) {
    const allLive = collectLiveVideos();
    let videos = label
      ? allLive.filter(v => v.srcObject?.getVideoTracks?.().some(t => t.label === label))
      : allLive;
    if (videos.length === 0 && allLive.length === 1) videos = allLive;
    if (videos.length !== 1) return '';
    const video = videos[0];
    if (video.readyState < 2 || !video.videoWidth || !video.videoHeight) return 'skip';
    const quality = video.getVideoPlaybackQuality?.();
    const count = quality && quality.totalVideoFrames - quality.droppedVideoFrames;
    if (count > 0 && lastFrames.get(video) === count) return 'skip';
    lastFrames.set(video, count);
    return readSource(video, video.videoWidth, video.videoHeight, false, canvas, false, fullFrame);
  }

  async function read(bytes, mirrored = false, canvas = document.createElement('canvas'), still = true, fullFrame = false) {
    await ensureReady();
    const bitmap = await createImageBitmap(new Blob([bytes]));
    try {
      return await readSource(bitmap, bitmap.width, bitmap.height, mirrored, canvas, still, fullFrame);
    } finally { bitmap.close(); }
  }

  async function readSource(source, width, height, mirrored, canvas, still = false, fullFrame = false) {
      const frame = fullFrame
        ? {x: 0.02, y: 0.04, w: 0.96, h: 0.92, fullFrame: true}
        : {x: 0.1, y: 0.25, w: 0.8, h: 0.5, fullFrame: false};
      const cropWidth = width * frame.w, cropHeight = height * frame.h;
      const maxW = fullFrame && !still ? 960 : 1600;
      const scale = Math.min(1, maxW / cropWidth);
      if (canvas.width !== Math.round(cropWidth * scale)) canvas.width = Math.round(cropWidth * scale);
      if (canvas.height !== Math.round(cropHeight * scale)) canvas.height = Math.round(cropHeight * scale);
      const ctx = canvas.getContext('2d', {willReadFrequently: true});
      ctx.setTransform(mirrored ? -1 : 1, 0, 0, 1, mirrored ? canvas.width : 0, 0);
      ctx.drawImage(source, width * frame.x, height * frame.y, cropWidth, cropHeight,
        0, 0, canvas.width, canvas.height);
      const regions = inspectGuide(canvas);
      if (!regions) {
        return JSON.stringify({usable: false, lines: []});
      }
      const lines = [];
      const maxRegions = fullFrame && !still ? 2 : regions.length;
      for (const region of regions.slice(0, maxRegions)) {
        lines.push(...await readRegion(canvas, region, still, frame));
        if (fullFrame && hasPlateText(lines)) break;
      }
      if (!hasPlateText(lines)) {
        lines.push(...await readRegion(canvas, {left: 0, top: 0, right: 1, bottom: 1}, still, frame));
      }
      return JSON.stringify({usable: true, lines});
  }

  async function snapshot(canvas) {
    if (!canvas || !canvas.width || !canvas.height) return new Uint8Array(0);
    const blob = await new Promise(resolve => canvas.toBlob(resolve, 'image/jpeg', 0.88));
    if (!blob) return new Uint8Array(0);
    return new Uint8Array(await blob.arrayBuffer());
  }

  async function close() {
    users = Math.max(0, users - 1);
    try { await ready; } catch (_) { /* Initialization already reported the error. */ }
    if (users > 0) return;
    const previous = worker;
    worker = null;
    ready = null;
    if (previous) await previous.terminate();
  }
  globalThis.SmartParkOCR = {prepare, read, readPreview, snapshot, close};
})();
