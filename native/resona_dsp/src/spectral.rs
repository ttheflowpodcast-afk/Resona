// Offline FFT kernels. Twiddles, permutation and Hann windows are reused across hops.
use super::{separate, valid};
use std::{f64::consts::TAU, slice};
type Complex = (f64, f64);
fn mul(a: Complex, b: Complex) -> Complex {
    (a.0 * b.0 - a.1 * b.1, a.1 * b.0 + a.0 * b.1)
}
struct Plan {
    window: Vec<f64>,
    permutation: Vec<usize>,
    roots: Vec<Complex>,
}
impl Plan {
    fn new(n: usize) -> Self {
        let roots: Vec<_> = (0..n)
            .map(|i| {
                let angle = TAU * i as f64 / n as f64;
                (angle.cos(), -angle.sin())
            })
            .collect();
        let window = roots.iter().map(|z| 0.5 * (1. - z.0)).collect();
        let permutation = (0..n)
            .map(|i| i.reverse_bits() >> (usize::BITS - n.trailing_zeros()))
            .collect();
        Self {
            window,
            permutation,
            roots,
        }
    }
    fn fft(&self, values: &mut [Complex], inverse: bool) {
        let n = self.window.len();
        for (i, &j) in self.permutation.iter().enumerate() {
            if i < j {
                values.swap(i, j)
            }
        }
        let mut width = 2;
        while width <= n {
            let half = width / 2;
            for block in values.chunks_exact_mut(width) {
                let (left, right) = block.split_at_mut(half);
                for j in 0..half {
                    let mut w = self.roots[j * (n / width)];
                    if inverse {
                        w.1 = -w.1;
                    }
                    let (x, y) = mul(right[j], w);
                    let (a, b) = left[j];
                    left[j] = (a + x, b + y);
                    right[j] = (a - x, b - y);
                }
            }
            width *= 2;
        }
        if inverse {
            for (a, b) in values {
                *a /= n as f64;
                *b /= n as f64;
            }
        }
    }
}

fn pulses(f0: &[f32]) -> Vec<f32> {
    let mut phase = 0.;
    let mut signal = Vec::with_capacity(f0.len() * 256);
    for (i, &v) in f0.iter().enumerate() {
        let a = (v as f64).ln();
        let b = (*f0.get(i + 1).unwrap_or(&v) as f64).ln();
        for j in 0..256 {
            let t = j as f64 / 256.;
            let f = (a * (1. - t) + b * t).exp();
            phase += f / 24000.;
            let theta = (TAU * phase) % TAU;
            let k = 11280. / f;
            let h = k.floor();
            let den = 2. * (theta * 0.5).sin();
            let wave = if den.abs() < 1e-7 {
                h
            } else {
                ((h + 0.5) * theta).sin() / den - 0.5
            };
            signal.push(((wave + (k - h) * ((h + 1.) * theta).cos()) * (2. / k).sqrt()) as f32);
        }
    }
    signal
}

fn filter(source: &[f32], coeff: &[f32], harmonic: bool, out: &mut [f32]) {
    let (n, steps, stride, count) = if harmonic {
        (512, 2, 98, 80)
    } else {
        (256, 4, 36, 32)
    };
    let hop = n / 4;
    let plan = Plan::new(n);
    let mut spec = vec![(0., 0.); n];
    let mut cep = spec.clone();
    let mut sum = vec![0.; out.len()];
    let mut norm = vec![0.; out.len()];
    let frames = source.len() / 256;
    for frame in 0..frames * steps + 3 {
        let sub = frame.min(frames * steps - 1);
        let a = stride * (sub / steps);
        let b = if harmonic {
            stride * ((sub + 1) / steps).min(frames - 1)
        } else {
            a
        };
        let average = |j: usize| 0.5 * (coeff[a + j] as f64 + coeff[b + j] as f64);
        cep.fill((0., 0.));
        for (i, z) in cep.iter_mut().enumerate().take(count) {
            z.0 = average(i) / (1. + 0.25 * i as f64);
        }
        cep[0].0 = 2. * cep[0].0 + coeff[a + stride - steps + sub % steps] as f64;
        if harmonic {
            for j in 1..=16 {
                cep[n - j].0 = average(79 + j) / (1. + 0.25 * j as f64);
            }
        }
        let base = frame * hop;
        for (i, z) in spec.iter_mut().enumerate() {
            let p = (i + base).wrapping_sub(n / 2);
            *z = (
                source.get(p).copied().unwrap_or(0.) as f64 * plan.window[i],
                0.,
            );
        }
        plan.fft(&mut cep, false);
        plan.fft(&mut spec, false);
        for (z, &(log_mag, phase)) in spec.iter_mut().zip(&cep) {
            let gain = log_mag.clamp(-14., 6.).exp();
            *z = mul(*z, (gain * phase.cos(), gain * phase.sin()));
        }
        plan.fft(&mut spec, true);
        for (i, &(v, _)) in spec.iter().enumerate() {
            let p = (i + base).wrapping_sub(n / 2);
            if p < out.len() {
                let w = plan.window[i];
                sum[p] += w * v;
                norm[p] += w * w;
            }
        }
    }
    for i in 0..out.len() {
        out[i] += (sum[i] / norm[i]) as f32;
    }
}
/// # Safety
/// All buffers must match the row-major sizes in resona.h and remain live through return.
#[no_mangle]
pub unsafe extern "C" fn resona_synthesize(
    f0: *const f32,
    frames: usize,
    harmonic: *const f32,
    nh: usize,
    noise: *const f32,
    nn: usize,
    excitation: *const f32,
    ne: usize,
    output: *mut f32,
    m: usize,
) -> i32 {
    if !(2..=384).contains(&frames)
        || m != frames * 256
        || nh != frames * 98
        || nn != frames * 36
        || ne != m
        || !valid(output, m)
    {
        return -1;
    }
    for (p, n) in [(f0, frames), (harmonic, nh), (noise, nn), (excitation, ne)] {
        if !valid(p, n)
            || !separate(p, n, output, m)
            || slice::from_raw_parts(p, n)
                .iter()
                .any(|v| !v.is_finite() || v.abs() > 1024.)
        {
            return -1;
        }
    }
    let pitch = slice::from_raw_parts(f0, frames);
    if pitch.iter().any(|v| !(50.0..=600.0).contains(v)) {
        return -1;
    }
    let out = slice::from_raw_parts_mut(output, m);
    out.fill(0.);
    filter(
        &pulses(pitch),
        slice::from_raw_parts(harmonic, nh),
        true,
        out,
    );
    filter(
        slice::from_raw_parts(excitation, ne),
        slice::from_raw_parts(noise, nn),
        false,
        out,
    );
    if out.iter().all(|v| v.is_finite()) {
        0
    } else {
        -1
    }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn fft_round_trip() {
        for n in [256, 512, 1024, 4096] {
            let plan = Plan::new(n);
            let mut data: Vec<_> = (0..n).map(|k| ((k as f64).cos(), 0.)).collect();
            let original = data.clone();
            plan.fft(&mut data, false);
            plan.fft(&mut data, true);
            for (a, b) in data.iter().zip(original) {
                assert!((a.0 - b.0).abs() < 1e-10 && a.1.abs() < 1e-10)
            }
        }
    }
    #[test]
    fn flat_response_matches_source() {
        let data: Vec<_> = (0..256 * 5).map(|i| (i as f32 * 0.23).sin()).collect();
        for (n, h) in [(98, true), (36, false)] {
            let mut out = vec![0.; data.len()];
            filter(&data, &vec![0.; n * 5], h, &mut out);
            assert!(data.iter().zip(out).all(|(x, y)| (x - y).abs() < 1e-6));
        }
    }
}

const BLOCK: usize = 65536;
const SPEC: usize = 4 * 2048 * 64;
fn large_valid(p: *const f32, n: usize) -> bool {
    !p.is_null() && p.is_aligned() && (p as usize).checked_add(n * 4).is_some()
}
fn reflect(i: isize, n: usize) -> usize {
    if i < 0 {
        (-i) as usize
    } else if i >= n as isize {
        2 * n - 2 - i as usize
    } else {
        i as usize
    }
}
/// # Safety
/// Caller owns disjoint buffers with counts given in resona.h.
#[no_mangle]
pub unsafe extern "C" fn resona_demucs_analysis(
    wave: *const f32,
    n: usize,
    features: *mut f32,
    m: usize,
) -> i32 {
    if n != 2 * BLOCK
        || m != SPEC
        || !valid(wave, n)
        || !large_valid(features, m)
        || !separate(wave, n, features, m)
    {
        return -1;
    }
    let x = slice::from_raw_parts(wave, n);
    if !x.iter().all(|v| v.is_finite() && v.abs() <= 8.) {
        return -1;
    }
    let y = slice::from_raw_parts_mut(features, m);
    let plan = Plan::new(4096);
    let mut data = vec![(0., 0.); 4096];
    for ch in 0..2 {
        for t in 0..64 {
            for (j, z) in data.iter_mut().enumerate() {
                let pos = reflect((t * 1024 + j) as isize - 1536, BLOCK);
                *z = (x[ch * BLOCK + pos] as f64 * plan.window[j], 0.);
            }
            plan.fft(&mut data, false);
            for (k, z) in data.iter().take(2048).enumerate() {
                let base = (2 * ch * 2048 + k) * 64 + t;
                y[base] = (z.0 / 64.) as f32;
                y[base + 2048 * 64] = (z.1 / 64.) as f32;
            }
        }
    }
    0
}
/// # Safety
/// See resona.h. Spectrum and time branch may be read concurrently but not written.
#[no_mangle]
pub unsafe extern "C" fn resona_demucs_inverse(
    spectrum: *const f32,
    n: usize,
    time: *const f32,
    m: usize,
    out: *mut f32,
    len: usize,
) -> i32 {
    if n != SPEC
        || m != 2 * BLOCK
        || len != m
        || !large_valid(spectrum, n)
        || !valid(time, m)
        || !valid(out, len)
        || !separate(out, len, spectrum, n)
        || !separate(time, m, out, len)
    {
        return -1;
    }
    let z = slice::from_raw_parts(spectrum, n);
    let xt = slice::from_raw_parts(time, m);
    if z.iter().chain(xt).any(|v| !v.is_finite()) {
        return -1;
    }
    let y = slice::from_raw_parts_mut(out, len);
    y.copy_from_slice(xt);
    let plan = Plan::new(4096);
    let mut data = vec![(0., 0.); 4096];
    for ch in 0..2 {
        for t in 0..64 {
            for k in 0..2048 {
                let base = (2 * ch * 2048 + k) * 64 + t;
                let re = z[base] as f64;
                let im = z[base + 2048 * 64] as f64;
                data[k] = (re, im);
                if k > 0 {
                    data[4096 - k] = (re, -im)
                }
            }
            data[2048] = (0., 0.);
            plan.fft(&mut data, true);
            for (j, &(re, _)) in data.iter().enumerate() {
                let p = (t * 1024 + j).wrapping_sub(1536);
                if p < BLOCK {
                    y[ch * BLOCK + p] += (re * plan.window[j] * 64. / 1.5) as f32;
                }
            }
        }
    }
    if y.iter().all(|v| v.is_finite()) {
        0
    } else {
        -1
    }
}

/// # Safety
/// Single 3s ECAPA frame, 16 kHz mono. Unpadded samples only, see resona.h.
#[no_mangle]
pub unsafe extern "C" fn resona_speaker(
    input: *const f32,
    n: usize,
    out: *mut f32,
    m: usize,
) -> i32 {
    if n != 48000
        || m != 301 * 80
        || !valid(input, n)
        || !valid(out, m)
        || !separate(input, n, out, m)
    {
        return -1;
    }
    let x = slice::from_raw_parts(input, n);
    if !x.iter().all(|v| v.is_finite() && v.abs() <= 8.) {
        return -1;
    }
    let y = slice::from_raw_parts_mut(out, m);
    let twiddle = std::array::from_fn(|k| {
        let a = TAU * k as f64 / 400.;
        (a.cos() as f32, -a.sin() as f32)
    });
    let mut filters = vec![Vec::new(); 80];
    let hz = |n: usize| 700. * ((1. + 8000. / 700.0_f64).powf(n as f64 / 81.) - 1.);
    for (b, filter) in filters.iter_mut().enumerate() {
        let center = hz(b + 1);
        let band = center - hz(b);
        for k in 0..201 {
            let w = 1. - (40. * k as f64 - center).abs() / band;
            if w > 0. {
                filter.push((k, w as f32))
            }
        }
    }
    let mut peak = -100f32;
    for t in 0..301 {
        let row = std::array::from_fn(|i| {
            let p = (t * 160 + i).wrapping_sub(200usize);
            x.get(p).copied().unwrap_or(0.) * (0.54 - 0.46 * twiddle[i].0)
        });
        let power = super::power(&row, &twiddle);
        for (b, filter) in filters.iter().enumerate() {
            let energy: f32 = filter.iter().map(|&(k, w)| w * power[k]).sum();
            let value = 10. * energy.max(1e-10).log10();
            y[t * 80 + b] = value;
            peak = peak.max(value);
        }
    }
    for b in 0..80 {
        let mut mean = 0f64;
        for t in 0..301 {
            let p = &mut y[t * 80 + b];
            *p = p.max(peak - 80.);
            mean += *p as f64;
        }
        for t in 0..301 {
            y[t * 80 + b] -= (mean / 301.) as f32;
        }
    }
    0
}
/// # Safety
/// Mono 22.05 kHz input. 128 frames use frequency-major order. 256 use time-major.
#[no_mangle]
pub unsafe extern "C" fn resona_tone_spectrum(
    input: *const f32,
    n: usize,
    out: *mut f32,
    m: usize,
) -> i32 {
    if ![32768, 65536].contains(&n)
        || m != 513 * (n / 256)
        || !valid(input, n)
        || !valid(out, m)
        || !separate(input, n, out, m)
    {
        return -1;
    }
    let x = slice::from_raw_parts(input, n);
    if !x.iter().all(|v| v.is_finite() && v.abs() <= 8.) {
        return -1;
    }
    let y = slice::from_raw_parts_mut(out, m);
    let plan = Plan::new(1024);
    let mut frame = vec![(0., 0.); 1024];
    for t in 0..n / 256 {
        for (i, z) in frame.iter_mut().enumerate() {
            let idx = reflect((t * 256 + i) as isize - 384, n);
            *z = (plan.window[i] * x[idx] as f64, 0.);
        }
        plan.fft(&mut frame, false);
        for (k, &(a, b)) in frame.iter().enumerate().take(513) {
            let index = if n == 32768 { k * 128 + t } else { t * 513 + k };
            y[index] = (a * a + b * b + 1e-6).sqrt() as f32;
        }
    }
    0
}
/// # Safety
/// Bounded offline mono rate conversion. Length is input samples times dst/src, rounded nearest.
#[no_mangle]
pub unsafe extern "C" fn resona_resample(
    input: *const f32,
    n: usize,
    src: u32,
    output: *mut f32,
    m: usize,
    dst: u32,
) -> i32 {
    if !valid(input, n)
        || !valid(output, m)
        || !separate(input, n, output, m)
        || ![16000, 22050, 24000, 44100, 48000].contains(&src)
        || ![16000, 22050, 24000, 44100, 48000].contains(&dst)
        || m != (n * dst as usize + src as usize / 2) / src as usize
    {
        return -1;
    }
    let x = slice::from_raw_parts(input, n);
    if x.iter().any(|s| !s.is_finite() || s.abs() > 8.) {
        return -1;
    }
    let y = slice::from_raw_parts_mut(output, m);
    if src == dst {
        y.copy_from_slice(x);
        return 0;
    }
    fn gcd(a: usize, b: usize) -> usize {
        if b == 0 {
            a
        } else {
            gcd(b, a % b)
        }
    }
    let div = gcd(src as usize, dst as usize);
    let (up, down) = (dst as usize / div, src as usize / div);
    let cut = 0.94 * (up as f64 / down as f64).min(1.);
    let mut weights = vec![[0f64; 64]; up];
    for (phase, row) in weights.iter_mut().enumerate() {
        let mut total = 0.;
        for (j, w) in row.iter_mut().enumerate() {
            let p = j as f64 - 31. - phase as f64 / up as f64;
            let a = p * cut * std::f64::consts::PI;
            let sinc = if a == 0. { 1. } else { a.sin() / a };
            let window = 0.5 + 0.5 * (p * std::f64::consts::PI / 32.).cos();
            *w = sinc * window;
            total += *w;
        }
        for v in row {
            *v /= total;
        }
    }
    for (i, sample) in y.iter_mut().enumerate() {
        let offset = (i * down / up) as isize - 31;
        let mut v = 0.;
        for (j, w) in weights[i * down % up].iter().enumerate() {
            let k = (offset + j as isize).clamp(0, n as isize - 1) as usize;
            v += x[k] as f64 * w;
        }
        *sample = v as f32;
    }
    0
}
