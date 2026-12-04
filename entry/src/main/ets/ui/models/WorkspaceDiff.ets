// Return a compact line comparison. For larger inputs the caller displays each side directly.
export function workspaceDiff(before: string, after: string): string | undefined {
  const left = before === '' ? [] : before.replace(/\r\n/g, '\n').split('\n');
  const right = after === '' ? [] : after.replace(/\r\n/g, '\n').split('\n');
  let first = 0;
  while (first < left.length && first < right.length && left[first] === right[first]) {
    first++;
  }
  let lastLeft = left.length;
  let lastRight = right.length;
  while (lastLeft > first && lastRight > first && left[lastLeft - 1] === right[lastRight - 1]) {
    lastLeft--;
    lastRight--;
  }
  const n = lastLeft - first;
  const m = lastRight - first;
  if (n + m === 0) {
    return '';
  }
  if ((n + 1) * (m + 1) > 200000 || n + m > 900 || before.length + after.length > 160000) {
    return undefined;
  }
  const stride = m + 1;
  const retained = new Uint16Array((n + 1) * stride);
  for (let i = n - 1; i >= 0; i--) {
    for (let j = m - 1; j >= 0; j--) {
      const cell = i * stride + j;
      retained[cell] = left[first + i] === right[first + j] ? 1 + retained[cell + stride + 1] :
        Math.max(retained[cell + 1], retained[cell + stride]);
    }
  }
  const lines: string[] = [];
  const start = Math.max(0, first - 3);
  const trailing = Math.min(3, left.length - lastLeft);
  const leading = first - start;
  lines.push('@@ -' + (start + 1).toString() + ',' + (n + leading + trailing).toString() +
    ' +' + (start + 1).toString() + ',' + (m + leading + trailing).toString() + ' @@');
  for (let at = start; at < first; at++) {
    lines.push(' ' + left[at]);
  }
  let i = 0;
  let j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && left[first + i] === right[first + j]) {
      lines.push(' ' + left[first + i]);
      i++;
      j++;
    } else if (i < n && (j === m || retained[(i + 1) * stride + j] >= retained[i * stride + j + 1])) {
      lines.push('-' + left[first + i]);
      i++;
    } else {
      lines.push('+' + right[first + j]);
      j++;
    }
  }
  for (let at = 0; at < trailing; at++) {
    lines.push(' ' + left[lastLeft + at]);
  }
  return lines.join('\n');
}
