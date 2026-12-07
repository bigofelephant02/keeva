//! Scripted transport facts at the public Core HTTP effect seam.
use std::collections::VecDeque;

use keelune_core::{Core, Effect, Event, Outcome, Reply};
use keelune_platform::{HttpError, HttpMethod, HttpRequest, HttpResponse};

use super::{FakePlatform, run_effect};

#[derive(Default)]
pub struct FakeHttp {
    responses: VecDeque<Result<HttpResponse, HttpError>>,
    requests: Vec<HttpRequest>,
}

impl FakeHttp {
    pub fn push(&mut self, response: Result<HttpResponse, HttpError>) {
        self.responses.push_back(response);
    }

    pub fn requests(&self) -> &[HttpRequest] {
        &self.requests
    }

    pub fn count(&self, method: HttpMethod) -> usize {
        self.requests
            .iter()
            .filter(|request| request.method == method)
            .count()
    }

    pub fn execute(&mut self, core: &Core, effect: Effect) -> Option<Outcome> {
        let Effect::HttpRequest { token, request } = effect else {
            panic!("fake HTTP only executes transport effects");
        };
        if request.mutating && !core.claim_effect(token) {
            return None;
        }
        if !core.begin_http_task(token) {
            return None;
        }
        self.requests.push(request);
        Some(Outcome::HttpResponse {
            token,
            result: self
                .responses
                .pop_front()
                .expect("HTTP response must be scripted"),
        })
    }

    pub fn drive(
        &mut self,
        core: &Core,
        platform: &mut FakePlatform,
        reply: Reply,
        now_ms: u64,
    ) -> Vec<Event> {
        let mut queue = VecDeque::from(reply.effects);
        let mut events = reply.events;
        while let Some(effect) = queue.pop_front() {
            let outcome = if matches!(effect, Effect::HttpRequest { .. }) {
                self.execute(core, effect)
            } else {
                run_effect(core, platform, effect).0
            };
            if let Some(outcome) = outcome {
                let reply = core.report(outcome, now_ms);
                queue.extend(reply.effects);
                events.extend(reply.events);
            }
        }
        events
    }
}
