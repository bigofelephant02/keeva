//! Scripted transport and test driver at the Core HTTP task seam.

use std::collections::VecDeque;
use std::fmt;
use std::sync::Mutex;
use std::time::Duration;

use keelune_core::http::{
    HttpError, HttpMethod, HttpResponse, HttpTransport, HttpWireFailure, HttpWireRequest,
    HttpWireResponse, SliceWireBody,
};
use keelune_core::{Core, Event, HttpTaskSpec, Reply, Zeroizing};

use super::{FakePlatform, run_effect};

#[allow(dead_code)]
#[derive(Clone, PartialEq, Eq)]
pub struct RecordedHttpRequest {
    pub method: HttpMethod,
    pub url: Zeroizing<String>,
    pub headers: Vec<(String, Zeroizing<String>)>,
    pub body: Zeroizing<Vec<u8>>,
    pub connect_timeout: Duration,
    pub io_timeout: Duration,
    pub max_response_bytes: u64,
}

#[allow(dead_code)]
impl RecordedHttpRequest {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers
            .iter()
            .find(|(header_name, _)| header_name.eq_ignore_ascii_case(name))
            .map(|(_, value)| value.as_str())
    }
}

impl fmt::Debug for RecordedHttpRequest {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("RecordedHttpRequest")
            .field("method", &self.method)
            .field("body_len", &self.body.len())
            .field("connect_timeout", &self.connect_timeout)
            .field("io_timeout", &self.io_timeout)
            .field("max_response_bytes", &self.max_response_bytes)
            .finish_non_exhaustive()
    }
}

type WireStep =
    Box<dyn FnOnce(&HttpWireRequest<'_>) -> Result<HttpWireResponse, HttpWireFailure> + Send>;

#[derive(Default)]
struct FakeHttpState {
    responses: VecDeque<WireStep>,
    requests: Vec<RecordedHttpRequest>,
}

#[derive(Default)]
pub struct FakeHttp {
    state: Mutex<FakeHttpState>,
}

#[allow(dead_code)]
pub struct HookHttp<'a, F> {
    inner: &'a FakeHttp,
    callback: Mutex<F>,
}

impl<F> HttpTransport for HookHttp<'_, F>
where
    F: FnMut(&HttpWireRequest<'_>) -> Result<HttpWireResponse, HttpWireFailure> + Send,
{
    fn send_once(&self, req: &HttpWireRequest<'_>) -> Result<HttpWireResponse, HttpWireFailure> {
        self.inner.record(req);
        let mut callback = self.callback.lock().expect("hook HTTP mutex poisoned");
        callback(req)
    }
}

#[allow(dead_code)]
impl FakeHttp {
    pub fn into_wire(response: HttpResponse) -> HttpWireResponse {
        HttpWireResponse {
            status: response.status,
            headers: response
                .headers
                .into_iter()
                .map(|header| {
                    (
                        header.name,
                        Zeroizing::new(header.value.as_bytes().to_vec()),
                    )
                })
                .collect(),
            body: Box::new(SliceWireBody::new(response.body)),
        }
    }

    pub fn push(&self, response: Result<HttpResponse, HttpWireFailure>) {
        self.push_wire(response.map(Self::into_wire));
    }

    pub fn push_wire(&self, response: Result<HttpWireResponse, HttpWireFailure>) {
        self.push_fn(move |_| response);
    }

    pub fn push_before_send(&self, kind: HttpError) {
        self.push_wire(Err(HttpWireFailure::BeforeSend { kind, detail: None }));
    }

    pub fn push_after_send(&self, kind: HttpError) {
        self.push_wire(Err(HttpWireFailure::AfterSend { kind, detail: None }));
    }

    pub fn push_fn<F>(&self, step: F)
    where
        F: FnOnce(&HttpWireRequest<'_>) -> Result<HttpWireResponse, HttpWireFailure>
            + Send
            + 'static,
    {
        self.state
            .lock()
            .expect("fake HTTP mutex poisoned")
            .responses
            .push_back(Box::new(step));
    }

    pub fn hook<'a, F>(&'a self, callback: F) -> HookHttp<'a, F>
    where
        F: FnMut(&HttpWireRequest<'_>) -> Result<HttpWireResponse, HttpWireFailure> + Send + 'a,
    {
        HookHttp {
            inner: self,
            callback: Mutex::new(callback),
        }
    }

    pub fn requests(&self) -> Vec<RecordedHttpRequest> {
        self.state
            .lock()
            .expect("fake HTTP mutex poisoned")
            .requests
            .clone()
    }

    pub fn last_request(&self) -> Option<RecordedHttpRequest> {
        self.state
            .lock()
            .expect("fake HTTP mutex poisoned")
            .requests
            .last()
            .cloned()
    }

    pub fn count(&self, method: HttpMethod) -> usize {
        self.state
            .lock()
            .expect("fake HTTP mutex poisoned")
            .requests
            .iter()
            .filter(|request| request.method == method)
            .count()
    }

    pub fn run_task(&self, core: &Core, task: HttpTaskSpec, now_ms: u64) -> Option<Reply> {
        if task.mutating && !core.claim_effect(task.token) {
            return None;
        }
        Some(core.run_http_task(task.token, self, now_ms))
    }

    pub fn drive(
        &self,
        core: &Core,
        platform: &mut FakePlatform,
        reply: Reply,
        now_ms: u64,
    ) -> Vec<Event> {
        let mut effects = VecDeque::from(reply.effects);
        let mut http_tasks = VecDeque::from(reply.http_tasks);
        let mut events = reply.events;
        loop {
            if let Some(effect) = effects.pop_front() {
                if let (Some(outcome), _) = run_effect(core, platform, effect) {
                    let next = core.report(outcome, now_ms);
                    effects.extend(next.effects);
                    http_tasks.extend(next.http_tasks);
                    events.extend(next.events);
                }
            } else if let Some(task) = http_tasks.pop_front() {
                if let Some(next) = self.run_task(core, task, now_ms) {
                    effects.extend(next.effects);
                    http_tasks.extend(next.http_tasks);
                    events.extend(next.events);
                }
            } else {
                break;
            }
        }
        events
    }

    fn record(&self, req: &HttpWireRequest<'_>) {
        self.state
            .lock()
            .expect("fake HTTP mutex poisoned")
            .requests
            .push(RecordedHttpRequest {
                method: req.method,
                url: Zeroizing::new(req.url.to_owned()),
                headers: req.headers.to_vec(),
                body: Zeroizing::new(req.body.to_vec()),
                connect_timeout: req.connect_timeout,
                io_timeout: req.io_timeout,
                max_response_bytes: req.max_response_bytes,
            });
    }
}

impl HttpTransport for FakeHttp {
    fn send_once(&self, req: &HttpWireRequest<'_>) -> Result<HttpWireResponse, HttpWireFailure> {
        let step = {
            let mut guard = self.state.lock().expect("fake HTTP mutex poisoned");
            guard.requests.push(RecordedHttpRequest {
                method: req.method,
                url: Zeroizing::new(req.url.to_owned()),
                headers: req.headers.to_vec(),
                body: Zeroizing::new(req.body.to_vec()),
                connect_timeout: req.connect_timeout,
                io_timeout: req.io_timeout,
                max_response_bytes: req.max_response_bytes,
            });
            guard
                .responses
                .pop_front()
                .expect("HTTP response must be scripted")
        };
        step(req)
    }
}
