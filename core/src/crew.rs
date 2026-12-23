//! Two crew. In a multicrew aircraft (AH-64D: pilot and CPG) both seats can run Export.lua and
//! send to the bridge. Each copy counts its own `seq`, so one shared tracker would throw away
//! most of one seat's updates, and both seats' `jet` updates would make the aircraft stutter.
//!
//! [`Crew`] keeps a tracker per sender and lets one seat lead: only the lead's `jet`, `hello`
//! and `cm` go through (both seats see the same countermeasure counts, so taking both would
//! double the flares). If the lead's `jet` has no turret or sight angles but the other seat's
//! has fresh ones (a gunner whose copy is calibrated), they are filled in. If the lead goes
//! quiet for [`LEAD_TIMEOUT`] s, the next seat heard takes over.
//!
//! Only the Export.lua stream goes through here; the mission script runs once, on the host.

use crate::messages::{DcsMsg, SeqTracker};
use std::collections::HashMap;
use std::net::SocketAddr;

pub const LEAD_TIMEOUT: f64 = 2.0;
pub const FILL_FRESH: f64 = 0.5;

#[derive(Debug, PartialEq)]
pub enum Verdict {
    Forward(DcsMsg),
    /// Old or repeated for its sender
    Stale,
    /// From the seat that isn't leading; its turret / sight angles were kept for filling in
    Held,
}

#[derive(Default)]
pub struct Crew {
    lead: Option<SocketAddr>,
    heard: HashMap<SocketAddr, f64>,
    seq: HashMap<SocketAddr, SeqTracker>,
    turret: Option<(f64, f64, f64)>,
    sight: Option<(f64, f64, bool, f64)>,
}

impl Crew {
    /// `now` is any steady clock in seconds.
    pub fn admit(&mut self, from: SocketAddr, now: f64, msg: DcsMsg) -> Verdict {
        if !self.seq.entry(from).or_default().accept_ts(msg.seq(), msg.ts()) {
            return Verdict::Stale;
        }
        self.heard.insert(from, now);
        let lead_gone = match self.lead {
            None => true,
            Some(l) => now - self.heard.get(&l).copied().unwrap_or(f64::NEG_INFINITY) > LEAD_TIMEOUT,
        };
        if lead_gone {
            self.lead = Some(from);
        }
        let leading = self.lead == Some(from);
        match msg {
            DcsMsg::Jet { seq, ts, lat, lon, agl, hdg, pitch, bank, vel, gear, flaps, ab, mut gaz, mut gel, mut taz, mut tel, mut las, alt } => {
                if let (Some(a), Some(e)) = (gaz, gel) {
                    self.turret = Some((a, e, now));
                }
                if let (Some(a), Some(e)) = (taz, tel) {
                    self.sight = Some((a, e, las, now));
                }
                if !leading {
                    return Verdict::Held;
                }
                if gaz.is_none() {
                    if let Some((a, e, _)) = self.turret.filter(|t| now - t.2 <= FILL_FRESH) {
                        (gaz, gel) = (Some(a), Some(e));
                    }
                }
                if taz.is_none() {
                    if let Some((a, e, l, _)) = self.sight.filter(|s| now - s.3 <= FILL_FRESH) {
                        (taz, tel, las) = (Some(a), Some(e), l);
                    }
                }
                Verdict::Forward(DcsMsg::Jet { seq, ts, lat, lon, agl, hdg, pitch, bank, vel, gear, flaps, ab, gaz, gel, taz, tel, las, alt })
            }
            m if leading => Verdict::Forward(m),
            _ => Verdict::Held,
        }
    }

    pub fn lead(&self) -> Option<SocketAddr> {
        self.lead
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn jet(seq: u64, extra: &str) -> DcsMsg {
        DcsMsg::parse(format!(r#"{{"t":"jet","seq":{seq},"ts":1,"lat":41.98,"lon":44.11,"agl":30,"hdg":0,"pitch":0,"bank":0{extra}}}"#).as_bytes()).unwrap()
    }
    fn fwd_jet(v: Verdict) -> (Option<f64>, Option<f64>, Option<f64>, bool) {
        match v {
            Verdict::Forward(DcsMsg::Jet { gaz, taz, tel, las, .. }) => (gaz, taz, tel, las),
            other => panic!("expected a forwarded jet, got {other:?}"),
        }
    }

    #[test]
    fn two_seats_one_lead() {
        let pilot: SocketAddr = "10.0.0.2:50000".parse().unwrap();
        let cpg: SocketAddr = "10.0.0.3:50001".parse().unwrap();
        let mut c = Crew::default();
        // pilot heard first: leads. Its seq is far ahead of the gunner's; neither drops the other.
        assert!(matches!(c.admit(pilot, 0.0, jet(900, "")), Verdict::Forward(_)));
        assert_eq!(c.admit(cpg, 0.01, jet(5, r#","taz":12,"tel":-8,"las":true"#)), Verdict::Held);
        // the gunner's fresh sight fills the pilot's update
        assert_eq!(fwd_jet(c.admit(pilot, 0.03, jet(901, ""))), (None, Some(12.0), Some(-8.0), true));
        // a repeat from either seat is stale for that seat only
        assert_eq!(c.admit(pilot, 0.04, jet(901, "")), Verdict::Stale);
        assert_eq!(c.admit(cpg, 0.05, jet(5, "")), Verdict::Stale);
        // a stale sight is not used
        assert_eq!(fwd_jet(c.admit(pilot, 1.0, jet(902, ""))), (None, None, None, false));
        // the lead's own angles win over the other seat's
        let _ = c.admit(cpg, 1.01, jet(6, r#","gaz":30,"gel":-5"#));
        assert_eq!(fwd_jet(c.admit(pilot, 1.02, jet(903, r#","gaz":-10,"gel":0"#))).0, Some(-10.0));
        // countermeasures and hello only from the lead
        let cm = |seq| DcsMsg::parse(format!(r#"{{"t":"cm","seq":{seq},"ts":2,"flare":2}}"#).as_bytes()).unwrap();
        assert_eq!(c.admit(cpg, 1.1, cm(7)), Verdict::Held);
        assert!(matches!(c.admit(pilot, 1.1, cm(904)), Verdict::Forward(_)));
        // pilot quiet for more than 2 s: the gunner takes over
        assert!(matches!(c.admit(cpg, 3.2, jet(8, "")), Verdict::Forward(_)));
        assert_eq!(c.lead(), Some(cpg));
        assert_eq!(c.admit(pilot, 3.3, jet(905, "")), Verdict::Held);
    }
}
