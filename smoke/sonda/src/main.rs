// Puts the photo on the clipboard exactly as message_copy.rs does, and says what happened.
use std::time::Instant;
fn main() {
    let file = std::env::args().nth(1).unwrap();
    let t = Instant::now();
    let rgba = image::open(&file).unwrap().into_rgba8();
    println!("  decoded {}x{} in {:?}", rgba.width(), rgba.height(), t.elapsed());
    for n in 1..=3 {
        let t = Instant::now();
        let mut board = arboard::Clipboard::new().unwrap();
        let r = board.set_image(arboard::ImageData { width: rgba.width() as usize, height: rgba.height() as usize, bytes: rgba.as_raw().as_slice().into() });
        println!("  try {n}: {r:?} after {:?}", t.elapsed());
        if r.is_ok() { break; }
        std::thread::sleep(std::time::Duration::from_millis(300));
    }
    println!("  read back: {:?}", arboard::Clipboard::new().unwrap().get_image().map(|i| (i.width, i.height)));
}
