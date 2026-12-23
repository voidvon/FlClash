//! FlutterMacOS's `-[FlutterEngine onVSync:]` fires `FlutterEngineOnVsync(..., 0, 0)`
//! synchronously when no view controller is attached, spinning `CFRunLoopSource0` at
//! zero delay and starving `DispatchQueue.main`; see `.agents/flutter-upgrade.md`.

use block2::RcBlock;
use objc2::rc::Retained;
use objc2::runtime::{AnyClass, AnyObject, Imp, Sel};
use objc2::{msg_send, sel, MainThreadMarker};
use objc2_foundation::NSRunLoop;
use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Mutex, OnceLock};

type OnVSync = unsafe extern "C-unwind" fn(*mut AnyObject, Sel, usize);

static ORIGINAL: OnceLock<OnVSync> = OnceLock::new();
static DETACHED: AtomicBool = AtomicBool::new(false);

thread_local! {
    static PENDING: RefCell<Vec<(Retained<AnyObject>, usize)>> = const { RefCell::new(Vec::new()) };
}

struct SendEngine(Retained<AnyObject>);

// SAFETY: only unpacked on the main run loop via `performBlock`.
unsafe impl Send for SendEngine {}

fn should_park(detached: bool, has_view_controller: bool) -> bool {
    detached && !has_view_controller
}

fn park_or_forward(engine: Retained<AnyObject>, selector: Sel, baton: usize, original: OnVSync) {
    let has_view_controller = unsafe {
        let vc: *mut AnyObject = msg_send![&*engine, viewController];
        !vc.is_null()
    };
    if should_park(DETACHED.load(Ordering::Acquire), has_view_controller) {
        PENDING.with(|pending| pending.borrow_mut().push((engine, baton)));
        return;
    }
    let raw = (&*engine as *const AnyObject).cast_mut();
    unsafe { original(raw, selector, baton) };
}

unsafe extern "C-unwind" fn guarded(engine: *mut AnyObject, selector: Sel, baton: usize) {
    let Some(original) = ORIGINAL.get().copied() else {
        return;
    };
    if !DETACHED.load(Ordering::Acquire) {
        original(engine, selector, baton);
        return;
    }
    let Some(retained) = Retained::retain(engine) else {
        return;
    };
    if MainThreadMarker::new().is_some() {
        park_or_forward(retained, selector, baton, original);
        return;
    }
    let payload = Mutex::new(Some(SendEngine(retained)));
    let block = RcBlock::new(move || {
        if let Some(SendEngine(engine)) = payload.lock().ok().and_then(|mut slot| slot.take()) {
            park_or_forward(engine, selector, baton, original);
        }
    });
    NSRunLoop::mainRunLoop().performBlock(&block);
}

pub fn install() {
    let selector = sel!(onVSync:);
    let Some(method) =
        AnyClass::get(c"FlutterEngine").and_then(|class| class.instance_method(selector))
    else {
        return;
    };
    ORIGINAL.get_or_init(|| unsafe {
        let replacement = std::mem::transmute::<OnVSync, Imp>(guarded);
        std::mem::transmute::<Imp, OnVSync>(method.set_implementation(replacement))
    });
}

pub fn set_detached(detached: bool) {
    DETACHED.store(detached, Ordering::Release);
}

pub fn resume_after_attach(_mtm: MainThreadMarker) {
    DETACHED.store(false, Ordering::Release);
    let Some(original) = ORIGINAL.get().copied() else {
        return;
    };
    let queued = PENDING.with(|pending| std::mem::take(&mut *pending.borrow_mut()));
    for (engine, baton) in queued {
        let raw = (&*engine as *const AnyObject).cast_mut();
        unsafe { original(raw, sel!(onVSync:), baton) };
    }
}

#[cfg(test)]
mod tests {
    use super::should_park;

    #[test]
    fn parks_only_when_detached_without_a_view_controller() {
        assert!(should_park(true, false));
        assert!(!should_park(true, true));
        assert!(!should_park(false, false));
        assert!(!should_park(false, true));
    }
}
