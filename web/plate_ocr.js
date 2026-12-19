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
      if (regionWidth < width * .17 || regionHeight < height * .08 ||
          ratio < 1.05 || ratio > 7 || fill < .35 ||
          (regionWidth > width * .96 && regionHeight > height * .96)) continue;
      const slope = plateSlope(queue, tail, width, left, regionWidth, regionHeight);
      const side = ratio < 2.2 ? plateSlope(queue, tail, width, top, regionHeight, regionWidth, true) : 0;
      const padX = -regionWidth * .01, padY = -regionHeight * .01;
      regions.push({left: Math.max(0, (left - padX) / width), top: Math.max(0, (top - padY) / height),
        right: Math.min(1, (right + 1 + padX) / width), bottom: Math.min(1, (bottom + 1 + padY) / height),
        slope, side, gain: 155 / threshold, area: regionWidth * regionHeight});
    }
    // shortcut: bright-region proposals need calibration for plates merged into a bright car body; OCR falls back to the guide.
    return regions.sort((a, b) => b.area - a.area).slice(0, 4);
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
    if (Math.abs(a - b) / variance > .035 || Math.abs(slope) < .04 ||
        Math.abs(slope) > .32 || Math.abs(slope) * width > height * .65) return 0;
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

  function textLines(data, region) {
    const lines = [];
    for (const block of data.blocks ?? []) for (const paragraph of block.paragraphs ?? []) {
      for (const line of paragraph.lines ?? []) {
        if (line.confidence < 70) continue;
        const b = line.bbox;
        const cx = region.width / 2, cy = region.height / 2;
        const dx = (b.x0 + b.x1) / 2 - cx, dy = (b.y0 + b.y1) / 2 - cy;
        const x = cx + dx * region.cos - dy * region.sin;
        const y = cy + dy * region.cos + dx * region.sin;
        const w = ((b.x1 - b.x0) * region.cos + (b.y1 - b.y0) * Math.abs(region.sin)) / 2;
        const h = ((b.y1 - b.y0) * region.cos + (b.x1 - b.x0) * Math.abs(region.sin)) / 2;
        const xScale = (region.right - region.left) * .8 / region.width;
        const yScale = (region.bottom - region.top) * .5 / region.height;
        lines.push({text: line.text,
          characterHeight: (b.y1 - b.y0) * yScale,
          left: .1 + region.left * .8 + (x - w) * xScale,
          top: .25 + region.top * .5 + (y - h) * yScale,
          right: .1 + region.left * .8 + (x + w) * xScale,
          bottom: .25 + region.top * .5 + (y + h) * yScale});
      }
    }
    return lines;
  }

  function hasPlateText(lines) {
    return /\d{2}[A-Z]{1,2}\d{4,6}/.test(lines.map(line => line.text).join('').replace(/[^A-Z0-9]/g, ''));
  }

  // Motorcycle plates use tall, narrow lettering. Trim the frame and read each
  // row separately, then map its box back into the original camera coordinates.
  async function readRows(canvas, coordinates, slant, texts) {
    const {width, height} = canvas;
    const row = document.createElement('canvas');
    const targetW = 220, targetH = 50;
    row.width = targetW + 32; row.height = targetH + 28;
    const ctx = row.getContext('2d', {willReadFrequently: true});
    const lines = [], rows = [];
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
      const {data} = await worker.recognize(row, {}, {text: true, blocks: true});
      rows.push(data.text.trim());
      for (const block of data.blocks ?? []) for (const p of block.paragraphs ?? []) {
        for (const line of p.lines ?? []) {
          const b = line.bbox;
          const offset = shear * (b.y0 + b.y1 - row.height) / 2;
          for (const k of ['x0', 'x1']) b[k] = x + (b[k] + offset - 16) * w / targetW;
          for (const k of ['y0', 'y1']) b[k] = y + (b[k] - 14) * h / targetH;
        }
      }
      const found = textLines(data, coordinates);
      if (found.length !== 1) continue;
      const text = found[0].text.replace(/[-.\s]/g, '');
      if (!(i === 0 ? /^\d{2}[A-Z]{1,2}\d?$/ : /^\d{4,5}$/).test(text)) continue;
      lines.push(found[0]);
    }
    if (rows.every(Boolean)) texts.add(rows.join('\n'));
    return lines;
  }

  async function readRegion(source, region, texts) {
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
      // Recover the upright width and height from the tilted bounding box.
      const w = (contentWidth * cos - contentHeight * Math.abs(sin)) / Math.cos(2 * angle);
      const h = (contentHeight * cos - contentWidth * Math.abs(sin)) / Math.cos(2 * angle);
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
    if (texts && region.area && sourceWidth / sourceHeight < 2.2) {
      const rows = await readRows(canvas, coordinates, region.side + region.slope, texts);
      if (rows.length === 2) return rows;
    }
    async function recognize() {
      const {data} = await worker.recognize(canvas, {}, {text: true, blocks: true});
      if (texts && data.text.trim()) texts.add(data.text.trim());
      return textLines(data, coordinates);
    }
    await worker.setParameters({tessedit_pageseg_mode: '6'});
    let lines = await recognize();
    if (hasPlateText(lines)) return lines;
    binarize(canvas);
    lines = await recognize();
    if (hasPlateText(lines)) return lines;
    await worker.setParameters({tessedit_pageseg_mode: '11'});
    return recognize();
  }

  // camera_web mirrors its preview with CSS. drawImage(video) already returns
  // the original pixels. Fall back to the controller JPEG if binding is unclear.
  const lastFrames = new WeakMap();
  async function readPreview(label, canvas) {
    if (!label) return '';
    const videos = [...document.querySelectorAll('flt-platform-view video')].filter(video => {
      const tracks = video.srcObject?.getVideoTracks?.();
      return tracks?.length === 1 && tracks[0].readyState === 'live' && tracks[0].label === label;
    });
    if (videos.length !== 1) return '';
    const video = videos[0];
    if (video.readyState < 2 || !video.videoWidth || !video.videoHeight) return 'skip';
    const quality = video.getVideoPlaybackQuality?.();
    const count = quality && quality.totalVideoFrames - quality.droppedVideoFrames;
    if (count > 0 && lastFrames.get(video) === count) return 'skip';
    lastFrames.set(video, count);
    return readSource(video, video.videoWidth, video.videoHeight, false, canvas);
  }

  async function read(bytes, mirrored = false, canvas = document.createElement('canvas'), still = true) {
    await ensureReady();
    const bitmap = await createImageBitmap(new Blob([bytes]));
    try {
      return await readSource(bitmap, bitmap.width, bitmap.height, mirrored, canvas, still);
    } finally { bitmap.close(); }
  }

  async function readSource(source, width, height, mirrored, canvas, still = false) {
      const cropWidth = width * .8, cropHeight = height * .5;
      const scale = Math.min(1, 1600 / cropWidth);
      if (canvas.width !== Math.round(cropWidth * scale)) canvas.width = Math.round(cropWidth * scale);
      if (canvas.height !== Math.round(cropHeight * scale)) canvas.height = Math.round(cropHeight * scale);
      const ctx = canvas.getContext('2d', {willReadFrequently: true});
      ctx.setTransform(mirrored ? -1 : 1, 0, 0, 1, mirrored ? canvas.width : 0, 0);
      ctx.drawImage(source, width * .1, height * .25, cropWidth, cropHeight,
        0, 0, canvas.width, canvas.height);
      const regions = inspectGuide(canvas);
      if (!regions && !still) {
        return JSON.stringify({usable: false, lines: []});
      }
      // Keep attempts separate. A prefix and a suffix from two plates must not mix.
      const texts = still ? new Set() : null;
      const lines = [];
      for (const region of regions ?? []) lines.push(...await readRegion(canvas, region, texts));
      const found = () => still
        ? [...texts].some(text => /^\d{2}[-.]?[A-Z]{1,2}\d?[-.\s]?\d{2,3}\.?\d{2}$/m.test(text)
          || /^\d{2}-8\d\n\d{3}\.\d{2}$/.test(text))
        : hasPlateText(lines);
      if (regions && !found()) {
        lines.push(...await readRegion(canvas, {left: 0, top: 0, right: 1, bottom: 1}, texts));
      }
      if (still && !found()) {
        canvas.width = Math.min(2000, width);
        canvas.height = Math.round(height * canvas.width / width);
        ctx.setTransform(mirrored ? -1 : 1, 0, 0, 1, mirrored ? canvas.width : 0, 0);
        ctx.drawImage(source, 0, 0, canvas.width, canvas.height);
        // A close-up may have both rows clipped by the preview guide.
        for (const region of inspectGuide(canvas) ?? []) {
          await readRegion(canvas, region, texts);
        }
        if (!found()) {
          await worker.setParameters({tessedit_pageseg_mode: '11'});
          const {data} = await worker.recognize(canvas);
          if (data.text.trim()) texts.add(data.text.trim());
        }
      }
      return JSON.stringify({usable: !!regions || !!texts?.size, lines, texts: texts ? [...texts] : undefined});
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
  globalThis.SmartParkOCR = {prepare, read, readPreview, close};
})();
