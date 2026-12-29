// A photo put on the clipboard while another thread of the same program keeps
// looking at it: what Notchy's own poll does, with nothing between the two.
use std::sync::{atomic::{AtomicBool, AtomicUsize, Ordering::Relaxed}, Arc, Mutex};
use std::time::{Duration, Instant};
static TURN: Mutex<()> = Mutex::new(());
fn main() {
    let file = std::env::args().nth(1).unwrap();
    let gap: u64 = std::env::args().nth(2).unwrap().parse().unwrap();
    let rgba = image::open(&file).unwrap().into_rgba8();
    for turns in [false, true] {
        let (stop, looks) = (Arc::new(AtomicBool::new(false)), Arc::new(AtomicUsize::new(0)));
        let poll = std::thread::spawn({ let (stop, looks) = (stop.clone(), looks.clone()); move || {
            let mut board = arboard::Clipboard::new().unwrap();
            while !stop.load(Relaxed) {
                { let _t = turns.then(|| TURN.lock().unwrap()); if board.get_text().is_ok() { looks.fetch_add(1, Relaxed); } }
                std::thread::sleep(Duration::from_millis(gap));
            }
        }});
        let (mut good, mut bad, mut why, t) = (0, 0, String::new(), Instant::now());
        for _ in 0..12 {
            let r = { let _t = turns.then(|| TURN.lock().unwrap());
                arboard::Clipboard::new().unwrap().set_image(arboard::ImageData { width: rgba.width() as usize, height: rgba.height() as usize, bytes: rgba.as_raw().as_slice().into() }) };
            match r { Ok(()) => good += 1, Err(e) => { bad += 1; why = e.to_string() } }
            std::thread::sleep(Duration::from_millis(37));
        }
        stop.store(true, Relaxed); poll.join().unwrap();
        println!("  one turn at a time: {turns}: {good} copied, {bad} lost in {:?} {why}", t.elapsed());
    }
}
