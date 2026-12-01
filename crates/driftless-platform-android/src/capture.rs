use rtrb::{Consumer, Producer, RingBuffer};
use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

static SESSION: Mutex<Option<Arc<Session>>> = Mutex::new(None);

thread_local! {
    static INPUT: RefCell<Option<CaptureInput>> = const { RefCell::new(None) };
}

struct CaptureInput {
    producer: Producer<f32>,
    session: Arc<Session>,
}

struct Session {
    rate: u32,
    output: Mutex<Option<Consumer<f32>>>,
    attached: AtomicBool,
    overrun: AtomicBool,
}

// The AudioRecord thread owns the producer for the entire projection session.
pub fn start_playback_capture(rate: u32) -> bool {
    if !(100..=384_000).contains(&rate) {
        return false;
    }
    let mut active = SESSION.lock().unwrap();
    if active.is_some() {
        return false;
    }
    let (producer, consumer) = RingBuffer::new(rate.div_ceil(20) as usize * 2);
    let session = Arc::new(Session {
        rate,
        output: Mutex::new(Some(consumer)),
        attached: AtomicBool::new(false),
        overrun: AtomicBool::new(false),
    });
    INPUT.with(|input| {
        *input.borrow_mut() = Some(CaptureInput {
            producer,
            session: Arc::clone(&session),
        });
    });
    *active = Some(session);
    true
}

pub fn push_playback_capture(samples: &[f32]) {
    INPUT.with(|input| {
        if let Some(CaptureInput { producer, session }) = input.borrow_mut().as_mut() {
            if session.attached.load(Ordering::Acquire) {
                let (_, remaining) = producer.push_partial_slice(samples);
                if !remaining.is_empty() {
                    session.overrun.store(true, Ordering::Release);
                }
            }
        }
    });
}

pub fn stop_playback_capture() {
    INPUT.with(|input| {
        if input.borrow_mut().take().is_some() {
            *SESSION.lock().unwrap() = None;
        }
    });
}

pub struct AndroidCapture {
    session: Arc<Session>,
    consumer: Option<Consumer<f32>>,
}

impl AndroidCapture {
    pub fn attach() -> Option<Self> {
        let session = Arc::clone(SESSION.lock().unwrap().as_ref()?);
        let mut consumer = session.output.lock().unwrap().take()?;
        while consumer.pop().is_ok() {}
        session.overrun.store(false, Ordering::Relaxed);
        session.attached.store(true, Ordering::Release);
        Some(Self {
            session,
            consumer: Some(consumer),
        })
    }

    pub fn rate(&self) -> u32 {
        self.session.rate
    }

    pub fn read(&mut self, samples: &mut [f32]) -> (usize, usize, bool) {
        let consumer = self.consumer.as_mut().unwrap();
        let available = consumer.slots();
        if self.session.overrun.swap(false, Ordering::AcqRel) {
            // Recover with fresh audio after a stall rather than playing the backlog.
            consumer.read_chunk(available).unwrap().commit_all();
            return (0, 0, true);
        }
        let count = available.min(samples.len());
        let chunk = consumer.read_chunk(count).unwrap();
        let (first, second) = chunk.as_slices();
        samples[..first.len()].copy_from_slice(first);
        samples[first.len()..count].copy_from_slice(second);
        chunk.commit_all();
        (count / 2, available / 2, false)
    }
}

impl Drop for AndroidCapture {
    fn drop(&mut self) {
        self.session.attached.store(false, Ordering::Release);
        *self.session.output.lock().unwrap() = self.consumer.take();
    }
}
