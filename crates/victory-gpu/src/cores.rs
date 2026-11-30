//! Which processors our own threads run on, where a processor has two kinds
//! of cores. `cpu_sets` and `keep_on_fast_cores` are fxceless/victory-fork's
//! (`framelog.rs`, commit 0b0074e0, GPL-3.0-or-later, as this).
//!
//! On a processor whose cores are all alike but many and each of them slow,
//! with two logical processors per core (a server part such as a Xeon E5-2680
//! v4: 14 cores, 28 threads, 2.4 to 3.3 GHz), the threads a frame waits for
//! are given whole cores of their own instead ([`own_of`],
//! `VICTORY_OWN_CORES`).

/// One logical processor of group 0, as the system describes it.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Cpu {
    /// The system's id of its processor set.
    id: u32,
    /// Its efficiency class (higher is faster).
    efficiency: u8,
    /// The core it is on: the logical processors of one core share it.
    core: u8,
    /// How much the scheduler favours its core (a processor's preferred
    /// cores, the fastest to boost; 0 where all are alike).
    scheduling: u8,
}

/// The system's processor sets of group 0.
fn cpu_sets() -> Vec<Cpu> {
    use windows_sys::Win32::System::SystemInformation::{GetSystemCpuSetInformation, SYSTEM_CPU_SET_INFORMATION};
    use windows_sys::Win32::System::Threading::GetCurrentProcess;
    let mut bytes = 0u32;
    // SAFETY: a size query, then the call into a buffer of that size.
    unsafe { GetSystemCpuSetInformation(std::ptr::null_mut(), 0, &mut bytes, GetCurrentProcess(), 0) };
    let mut buffer = vec![0u64; (bytes as usize).div_ceil(8).max(1)];
    // SAFETY: as above; the buffer holds `bytes` bytes, aligned for the records.
    let ok = unsafe { GetSystemCpuSetInformation(buffer.as_mut_ptr().cast(), bytes, &mut bytes, GetCurrentProcess(), 0) };
    let mut sets = Vec::new();
    let mut at = 0usize;
    while ok != 0 && at + size_of::<SYSTEM_CPU_SET_INFORMATION>() <= bytes as usize {
        // SAFETY: a record inside the buffer; each says its own size.
        let info = unsafe { &*(buffer.as_ptr().cast::<u8>().add(at).cast::<SYSTEM_CPU_SET_INFORMATION>()) };
        if info.Size == 0 {
            break;
        }
        // SAFETY: the record's type is CpuSet (the only one there is).
        let set = unsafe { &info.Anonymous.CpuSet };
        if set.Group == 0 {
            // SAFETY: both members of the union are plain integers; the
            // scheduling class is its first byte.
            let scheduling = unsafe { set.Anonymous2.SchedulingClass };
            sets.push(Cpu { id: set.Id, efficiency: set.EfficiencyClass, core: set.CoreIndex, scheduling });
        }
        at += info.Size as usize;
    }
    sets
}

/// The sets of the fastest class, if there are slower ones too.
fn fast_of(sets: &[Cpu]) -> Vec<u32> {
    let best = sets.iter().map(|c| c.efficiency).max().unwrap_or(0);
    let fast: Vec<u32> = sets.iter().filter(|c| c.efficiency == best).map(|c| c.id).collect();
    if fast.len() == sets.len() { Vec::new() } else { fast }
}

/// Whole cores kept for the threads a frame waits for, on a processor whose
/// cores are all alike.
#[derive(Debug, Default, PartialEq, Eq)]
struct Own {
    /// One logical processor of each kept core: where the threads a frame
    /// waits for run. The kept cores' other logical processors are in
    /// neither list, so nothing of this process shares a kept core with them.
    critical: Vec<u32>,
    /// Every logical processor of the other cores: where the rest of the
    /// process runs (the title's threads, our helpers, the driver's threads).
    rest: Vec<u32>,
}

/// How many cores [`own_of`] keeps when not told: on a processor with
/// two logical processors per core and 12 cores or more, a third of the
/// cores, 2 to 4 (Xeon E5-2680 v4, 14 cores: 4, leaving 10 cores and 20
/// logical processors to the title, whose console gives it 7 cores).
/// Fewer cores, or one logical processor per core: none (the processors
/// this fork was measured on, 6 and 8 cores, are left as they were).
fn own_count(physical: usize, smt: bool) -> usize {
    if smt && physical >= 12 { (physical / 3).clamp(2, 4) } else { 0 }
}

/// Splits a processor whose cores are all alike into cores kept for the
/// threads a frame waits for and the rest (`asked`: `VICTORY_OWN_CORES`, how
/// many cores; not given: [`own_count`]). None: nothing to keep (cores of two
/// kinds, which [`fast_of`] handles; too few cores; 0 asked).
///
/// Why: in the slow scenes one thread of the layer (the one that prepares and
/// submits each frame's work) is the limit, and on a processor with two
/// logical processors per core it shared its core with whatever the system
/// put on the other one: the title's threads, or our own copy helpers, which
/// spin while they wait for work. Two threads on one core each get about 60 to
/// 70 % of it. A server processor's slow cores (Broadwell at up to 3.3 GHz)
/// lose the most by that. The cores kept are those the scheduler favours
/// most, then the last ones: the first core takes most of the system's
/// interrupts and deferred calls (the graphics driver's among them).
fn own_of(sets: &[Cpu], asked: Option<usize>) -> Option<Own> {
    if sets.is_empty() || !fast_of(sets).is_empty() {
        return None;
    }
    // Each core: its index, the scheduler's class for it, its logical
    // processors in the system's order.
    let mut cores: Vec<(u8, u8, Vec<u32>)> = Vec::new();
    for cpu in sets {
        match cores.iter_mut().find(|c| c.0 == cpu.core) {
            Some(core) => {
                core.1 = core.1.max(cpu.scheduling);
                core.2.push(cpu.id);
            }
            None => cores.push((cpu.core, cpu.scheduling, vec![cpu.id])),
        }
    }
    let physical = cores.len();
    let smt = cores.iter().any(|c| c.2.len() > 1);
    // At least four cores stay for the rest of the process.
    let n = asked.unwrap_or_else(|| own_count(physical, smt)).min(physical.saturating_sub(4));
    if n == 0 {
        return None;
    }
    let mut order: Vec<usize> = (0..physical).collect();
    order.sort_by_key(|&i| (std::cmp::Reverse(cores[i].1), std::cmp::Reverse(cores[i].0)));
    let kept = &order[..n];
    let mut own = Own::default();
    for (i, core) in cores.iter().enumerate() {
        if kept.contains(&i) {
            own.critical.push(core.2[0]);
        } else {
            own.rest.extend_from_slice(&core.2);
        }
    }
    Some(own)
}

/// `VICTORY_OWN_CORES=<n>`: how many whole cores [`own_of`] keeps for the
/// threads a frame waits for (0: none, as before; not given: [`own_count`]).
fn own_asked() -> Option<usize> {
    std::env::var("VICTORY_OWN_CORES").ok().and_then(|v| v.trim().parse::<usize>().ok())
}

/// Where our threads go: the fast cores of a processor with two kinds, or
/// cores kept for them on one with many alike, or nothing asked.
enum Placement {
    Nothing,
    Fast(Vec<u32>),
    Own(Own),
}

/// The placement, worked out once, and how many logical processors there are.
fn placement() -> &'static (Placement, usize) {
    static PLACEMENT: std::sync::OnceLock<(Placement, usize)> = std::sync::OnceLock::new();
    PLACEMENT.get_or_init(|| {
        let sets = cpu_sets();
        let fast = fast_of(&sets);
        let placement = if !fast.is_empty() {
            Placement::Fast(fast)
        } else if let Some(own) = own_of(&sets, own_asked()) {
            Placement::Own(own)
        } else {
            Placement::Nothing
        };
        (placement, sets.len())
    })
}

/// `VICTORY_FAST_CORES`: 0: no thread asks; 1: the threads a frame waits for
/// one by one; 2 (the default): the threads they share their work with too;
/// 3: those that work beside the rest as well (lists translated, descriptors
/// made): more threads by then than the fast cores run at a time, while the
/// slow ones stood idle.
fn stage() -> u32 {
    static STAGE: std::sync::OnceLock<u32> = std::sync::OnceLock::new();
    *STAGE.get_or_init(|| std::env::var("VICTORY_FAST_CORES").ok().and_then(|v| v.trim().parse().ok()).unwrap_or(2))
}

/// On a processor with many cores alike ([`own_of`]): every thread of the
/// process that has not asked for processors of its own (the title's, the
/// driver's, our helpers) runs off the cores kept for the threads a frame
/// waits for. Called before the title starts, and again (once only takes
/// effect) by the first of those threads. Nothing on other processors, or
/// with `VICTORY_FAST_CORES=0` or `VICTORY_OWN_CORES=0`.
pub fn reserve_own_cores() {
    static DONE: std::sync::Once = std::sync::Once::new();
    DONE.call_once(|| {
        if stage() == 0 {
            return;
        }
        let (Placement::Own(own), of) = placement() else { return };
        use windows_sys::Win32::System::Threading::{GetCurrentProcess, SetProcessDefaultCpuSets};
        // SAFETY: our own process and a list of the system's own set ids.
        let ok = unsafe { SetProcessDefaultCpuSets(GetCurrentProcess(), own.rest.as_ptr(), own.rest.len() as u32) };
        if ok == 0 {
            tracing::warn!(error = %std::io::Error::last_os_error(), "the cores for the layer's frame threads could not be kept");
        } else {
            tracing::info!(
                kept = own.critical.len(),
                rest = own.rest.len(),
                of,
                "whole cores kept for the layer's frame threads; the rest of the process runs on the others (VICTORY_OWN_CORES=0: not)"
            );
        }
    });
}

/// Asks the system to run the calling thread, which a frame waits for, on
/// the fast cores only, where the processor has two kinds. That fork's submit
/// thread was found on a slow one in 1,529 looks of 24,021. (A selection of
/// processors is a preference the scheduler keeps unless nothing of it is
/// free.) The title's threads are not asked for. On a processor with many
/// cores alike: on the cores kept for these threads ([`own_of`]).
pub(crate) fn keep_on_fast_cores(what: &str) {
    ask(what, 1);
}

/// [`keep_on_fast_cores`] for one of the threads a submission's preparing or
/// a landing shares its work with.
pub(crate) fn keep_helper_on_fast_cores(what: &str) {
    ask(what, 2);
}

/// [`keep_on_fast_cores`] for one of many threads whose work is ahead of what
/// a frame waits for.
pub(crate) fn keep_many_on_fast_cores(what: &str) {
    ask(what, 3);
}

/// The priority our own threads that a frame waits for, and those they share
/// their work with, run at (`VICTORY_HELPER_PRIORITY=<n>`, a thread priority
/// from -2 to 2; not given: as made, normal, the submitting thread above
/// normal). A frame's timeline in the first gameplay area (run timeline,
/// 2026-11-26) had such threads woken and not running yet for 4-11 ms of its
/// chain: the listing threads up to 5.4 ms at a time, while the title's own
/// workers held every processor.
fn helper_priority() -> Option<i32> {
    static PRIORITY: std::sync::OnceLock<Option<i32>> = std::sync::OnceLock::new();
    *PRIORITY.get_or_init(|| {
        std::env::var("VICTORY_HELPER_PRIORITY").ok().and_then(|v| v.trim().parse::<i32>().ok()).map(|p| p.clamp(-2, 2))
    })
}

fn ask(what: &str, from: u32) {
    use windows_sys::Win32::System::Threading::{GetCurrentThread, SetThreadPriority, SetThreadSelectedCpuSets};
    if let Some(priority) = helper_priority() {
        // SAFETY: this thread's own priority.
        let set = unsafe { SetThreadPriority(GetCurrentThread(), priority) } != 0;
        tracing::debug!(what, priority, set, "the thread's priority (VICTORY_HELPER_PRIORITY)");
    }
    if stage() < from {
        return;
    }
    let (placement, of) = placement();
    let chosen = match placement {
        // All alike (or nothing known): nothing to ask for.
        Placement::Nothing => return,
        Placement::Fast(fast) => fast,
        // Cores kept: only the threads a frame waits for go there; their
        // helpers stay on the rest, which the process's default gives them.
        Placement::Own(own) => {
            reserve_own_cores();
            if from != 1 {
                return;
            }
            &own.critical
        }
    };
    // SAFETY: our own thread and a list of the system's own set ids.
    let ok = unsafe { SetThreadSelectedCpuSets(GetCurrentThread(), chosen.as_ptr(), chosen.len() as u32) };
    if ok == 0 {
        tracing::warn!(what, error = %std::io::Error::last_os_error(), "the thread could not be kept on its cores");
    } else if matches!(placement, Placement::Own(_)) {
        tracing::info!(what, cores = chosen.len(), of, "the thread runs on the cores kept for it (VICTORY_OWN_CORES=0: not)");
    } else {
        tracing::info!(what, fast = chosen.len(), of, "the thread is kept on the fast cores (VICTORY_FAST_CORES=0: not)");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn cpu(id: u32, efficiency: u8, core: u8) -> Cpu {
        Cpu { id, efficiency, core, scheduling: 0 }
    }

    /// A Xeon E5-2680 v4 as Windows numbers it: 14 cores, logical
    /// processors 2k and 2k+1 on core 2k.
    fn xeon_e5_2680_v4() -> Vec<Cpu> {
        (0..28u32).map(|i| cpu(256 + i, 0, (i & !1) as u8)).collect()
    }

    #[test]
    fn the_fast_cores_are_those_of_the_best_class_if_there_is_a_worse_one() {
        assert_eq!(fast_of(&[cpu(256, 1, 0), cpu(257, 1, 1), cpu(258, 0, 2)]), [256, 257]);
        assert!(fast_of(&[cpu(256, 0, 0), cpu(257, 0, 1)]).is_empty());
        assert!(fast_of(&[]).is_empty());
        assert!(!cpu_sets().is_empty());
        std::thread::spawn(|| keep_on_fast_cores("test")).join().unwrap();
    }

    #[test]
    fn a_many_core_server_processor_keeps_whole_cores_from_the_last_one_down() {
        let own = own_of(&xeon_e5_2680_v4(), None).expect("14 cores with two threads each");
        // Four cores kept (26, 24, 22, 20): one logical processor each.
        assert_eq!(own.critical, [256 + 20, 256 + 22, 256 + 24, 256 + 26]);
        // The other ten cores, both logical processors each; the kept cores'
        // siblings are in neither list.
        assert_eq!(own.rest, (256..256 + 20).collect::<Vec<u32>>());
    }

    #[test]
    fn cores_the_scheduler_favours_are_kept_first() {
        let mut sets = xeon_e5_2680_v4();
        for c in sets.iter_mut().filter(|c| c.core == 4 || c.core == 6) {
            c.scheduling = 1;
        }
        let own = own_of(&sets, Some(2)).unwrap();
        assert_eq!(own.critical, [256 + 4, 256 + 6]);
        assert_eq!(own.rest.len(), 24);
    }

    #[test]
    fn small_or_hybrid_processors_and_a_zero_asked_keep_nothing() {
        // 8 cores, 16 threads (the processors this fork was measured on): not unless asked.
        let ryzen: Vec<Cpu> = (0..16u32).map(|i| cpu(i, 0, (i & !1) as u8)).collect();
        assert_eq!(own_of(&ryzen, None), None);
        assert_eq!(own_of(&ryzen, Some(2)).unwrap().critical.len(), 2);
        // Asked for more than leaves four cores: four stay.
        assert_eq!(own_of(&ryzen, Some(8)).unwrap().rest.len(), 8);
        // One thread per core: not unless asked.
        let plain: Vec<Cpu> = (0..16u32).map(|i| cpu(i, 0, i as u8)).collect();
        assert_eq!(own_of(&plain, None), None);
        assert_eq!(own_of(&xeon_e5_2680_v4(), Some(0)), None);
        // Two kinds of cores: the fast cores' way, not this.
        let hybrid = [cpu(0, 1, 0), cpu(1, 1, 0), cpu(2, 0, 2), cpu(3, 0, 3)];
        assert_eq!(own_of(&hybrid, Some(1)), None);
        assert_eq!(own_of(&[], None), None);
    }
}
