use std::{ffi::c_void, slice};
type Cancel = Option<unsafe extern "C" fn(*mut c_void) -> i32>;
const LIMIT: usize = 16000 * 30;
const H: usize = 160;
fn valid(p: *const f32, n: usize) -> bool {
    !p.is_null()
        && p.is_aligned()
        && (2..=LIMIT).contains(&n)
        && (p as usize).checked_add(n * 4).is_some()
}
fn separate(a: *const f32, n: usize, b: *const f32, m: usize) -> bool {
    (a as usize) + 4 * n <= b as usize || (b as usize) + 4 * m <= a as usize
}
/// # Safety
/// Pass allocated buffers as specified in resona.h.
#[no_mangle]
pub unsafe extern "C" fn resona_overlap(
    a: *const f32,
    b: *const f32,
    out: *mut f32,
    n: usize,
) -> i32 {
    if !valid(a, n)
        || !valid(b, n)
        || !valid(out, n)
        || !separate(a, n, out, n)
        || !separate(b, n, out, n)
    {
        return -1;
    }
    let (a, b, y) = (
        slice::from_raw_parts(a, n),
        slice::from_raw_parts(b, n),
        slice::from_raw_parts_mut(out, n),
    );
    for i in 0..n {
        let w = i as f32 / (n - 1) as f32;
        y[i] = a[i] * (1. - w) + b[i] * w;
        if !y[i].is_finite() {
            return -1;
        }
    }
    0
}
/// # Safety
/// Pass allocated buffers and a valid optional cancellation callback per resona.h.
/// Offline only. On cancellation discard the partially written output.
#[no_mangle]
pub unsafe extern "C" fn resona_wsola(
    input: *const f32,
    n: usize,
    out: *mut f32,
    m: usize,
    cancel: Cancel,
    ctx: *mut c_void,
) -> i32 {
    if !valid(input, n)
        || !valid(out, m)
        || !separate(input, n, out, m)
        || n < 4 * H
        || m < 4 * H
        || m * 5 < n * 4
        || m * 5 > n * 6
    {
        return -1;
    }
    let x = slice::from_raw_parts(input, n);
    if x.iter().any(|v| !v.is_finite() || v.abs() > 8.) {
        return -1;
    }
    let y = slice::from_raw_parts_mut(out, m);
    if cancel.is_some_and(|f| f(ctx) != 0) {
        return -2;
    }
    if n == m {
        y.copy_from_slice(x);
        return 0;
    }
    y[..2 * H].copy_from_slice(&x[..2 * H]);
    let mut pos = H;
    while pos + H < m {
        if cancel.is_some_and(|f| f(ctx) != 0) {
            return -2;
        }
        let len = (m - pos).min(2 * H);
        let nominal = (pos * n / m).min(n - len);
        let mut best = nominal;
        let mut score = f32::NEG_INFINITY;
        for start in nominal.saturating_sub(100)..=(nominal + 100).min(n - len) {
            let (mut cross, mut power) = (0., 1e-12f32);
            for j in 0..H {
                let v = x[start + j];
                cross += v * y[pos + j];
                power += v * v;
            }
            let s = cross / power.sqrt() - 0.000001 * start.abs_diff(nominal) as f32;
            if s > score {
                score = s;
                best = start
            }
        }
        for j in 0..H {
            let w = j as f32 / (H - 1) as f32;
            y[pos + j] = y[pos + j] * (1. - w) + x[best + j] * w;
        }
        y[pos + H..pos + len].copy_from_slice(&x[best + H..best + len]);
        pos += H;
    }
    0
}
#[cfg(test)]
mod tests {
    use super::*;
    use std::ptr::null_mut;
    unsafe extern "C" fn stop(_: *mut c_void) -> i32 {
        1
    }
    #[test]
    fn duration_pitch() {
        let x: Vec<_> = (0..16000)
            .map(|i| (std::f32::consts::TAU * 220. * i as f32 / 16000.).sin())
            .collect();
        for m in [12800, 14617, 16000, 17503, 19200] {
            let mut y = vec![f32::NAN; m];
            assert_eq!(
                unsafe { resona_wsola(x.as_ptr(), x.len(), y.as_mut_ptr(), m, None, null_mut()) },
                0
            );
            assert!(y.iter().all(|v| v.is_finite()));
            let hz =
                y.windows(2).filter(|w| w[0] <= 0. && w[1] > 0.).count() as f32 * 16000. / m as f32;
            assert!((hz - 220.).abs() < 3., "{hz}");
        }
    }
    #[test]
    fn cancellation_and_validation() {
        let x = [1.; 800];
        let mut y = [0.; 800];
        unsafe {
            assert_eq!(
                resona_wsola(x.as_ptr(), 800, y.as_mut_ptr(), 800, Some(stop), null_mut()),
                -2
            );
            assert_eq!(
                resona_wsola(x.as_ptr(), 800, y.as_mut_ptr(), 10, None, null_mut()),
                -1
            );
            assert_eq!(resona_overlap(x.as_ptr(), x.as_ptr(), null_mut(), 800), -1);
            assert_eq!(
                resona_overlap(y.as_ptr(), x.as_ptr(), y.as_mut_ptr(), 800),
                -1
            );
        }
    }
    #[test]
    fn reconstruct() {
        let x = [0.5; 512];
        let mut y = [0.; 512];
        assert_eq!(
            unsafe { resona_overlap(x.as_ptr(), x.as_ptr(), y.as_mut_ptr(), 512) },
            0
        );
        assert!(y.iter().all(|v| (*v - 0.5).abs() < 1e-6));
    }
}

// 400 = 20 x 20. Fixed-size DFT for the Whisper frontend; no allocation per frame.
fn power(frame: &[f32; 400], twiddle: &[(f32, f32); 400]) -> [f32; 201] {
    let mut stage = [(0., 0.); 400];
    for r in 0..20 {
        for k in 0..20 {
            let mut s = (0., 0.);
            for j in 0..20 {
                let w = twiddle[(20 * j * k) % 400];
                let x = frame[r + 20 * j];
                s.0 += x * w.0;
                s.1 += x * w.1;
            }
            stage[r * 20 + k] = s;
        }
    }
    let mut result = [0.; 201];
    for k in 0..201 {
        let mut s = (0., 0.);
        for r in 0..20 {
            let a = stage[r * 20 + k % 20];
            let w = twiddle[(r * k) % 400];
            s.0 += a.0 * w.0 - a.1 * w.1;
            s.1 += a.0 * w.1 + a.1 * w.0;
        }
        result[k] = s.0 * s.0 + s.1 * s.1;
    }
    result
}
/// # Safety
/// Arguments must be valid and disjoint as specified in resona.h.
#[no_mangle]
pub unsafe extern "C" fn resona_mel(
    input: *const f32,
    n: usize,
    filters: *const f32,
    nf: usize,
    out: *mut f32,
    m: usize,
) -> i32 {
    if nf != 80 * 201
        || m != 80 * 3000
        || !valid(input, n)
        || !valid(filters, nf)
        || !valid(out, m)
        || !separate(input, n, out, m)
        || !separate(filters, nf, out, m)
    {
        return -1;
    }
    let x = slice::from_raw_parts(input, n);
    let f = slice::from_raw_parts(filters, nf);
    let y = slice::from_raw_parts_mut(out, m);
    if x.iter().chain(f).any(|v| !v.is_finite() || v.abs() > 16.) {
        return -1;
    }
    let twiddle = std::array::from_fn(|k| {
        let a = std::f64::consts::TAU * k as f64 / 400.;
        (a.cos() as f32, -a.sin() as f32)
    });
    let mut maximum = -10f32;
    y.fill(-10.);
    for t in 0..3000 {
        if t * 160 >= n + 200 {
            break;
        }
        let frame = std::array::from_fn(|j| {
            let index = (t * 160 + j).abs_diff(200);
            let i = if index >= 480000 {
                959998 - index
            } else {
                index
            };
            x.get(i).copied().unwrap_or(0.) * 0.5 * (1. - twiddle[j].0)
        });
        let spec = power(&frame, &twiddle);
        for b in 0..80 {
            let mut sum = 0.;
            for i in 0..201 {
                sum += f[b * 201 + i] * spec[i]
            }
            let level = sum.max(1e-10).log10();
            maximum = maximum.max(level);
            y[b * 3000 + t] = level;
        }
    }
    for v in y {
        *v = ((*v).max(maximum - 8.) + 4.) / 4.;
    }
    0
}
mod spectral;
