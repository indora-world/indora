// Copyright (c) 2026 Indora GbR and the Indora contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

//! OpenBikeControl BLE protocol: app information and button-state
//! notifications from an OpenBikeControl controller or bridge such as
//! BikeControl.

use uuid::Uuid;

/// Primary OpenBikeControl GATT service.
pub const SVC: Uuid = Uuid::from_u128(0xd273f680_d548_419d_b9d1_fa0472345229);
/// Button-state characteristic (notify from the controller/bridge).
pub const CH_BUTTON_STATE: Uuid = Uuid::from_u128(0xd273f681_d548_419d_b9d1_fa0472345229);
/// App-information characteristic (written by the trainer app).
pub const CH_APP_INFO: Uuid = Uuid::from_u128(0xd273f683_d548_419d_b9d1_fa0472345229);

const MSG_BUTTON_STATE: u8 = 0x01;
const MSG_APP_INFO: u8 = 0x04;
const APP_INFO_VERSION: u8 = 0x01;

pub const APP_ID: &str = "indora";

// Standard button IDs (PROTOCOL.md).
const BTN_SHIFT_UP: u8 = 0x01;
const BTN_SHIFT_DOWN: u8 = 0x02;
const BTN_GEAR_SET: u8 = 0x03;
const BTN_UP: u8 = 0x10;
const BTN_DOWN: u8 = 0x11;
const BTN_LEFT: u8 = 0x12;
const BTN_RIGHT: u8 = 0x13;
const BTN_CONFIRM: u8 = 0x14;
const BTN_BACK: u8 = 0x15;
const BTN_MENU: u8 = 0x16;
const BTN_CAMERA: u8 = 0x40;

/// Buttons this app advertises in its App Information message.
pub const SUPPORTED_BUTTONS: [u8; 11] = [
    BTN_SHIFT_UP,
    BTN_SHIFT_DOWN,
    BTN_GEAR_SET,
    BTN_UP,
    BTN_DOWN,
    BTN_LEFT,
    BTN_RIGHT,
    BTN_CONFIRM,
    BTN_BACK,
    BTN_MENU,
    BTN_CAMERA,
];

/// A controller action emitted for a button transition.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ControllerAction {
    ShiftUp,
    ShiftDown,
    GearSet(u16),
    NavLeft,
    NavUp,
    NavRight,
    NavDown,
    Confirm,
    Back,
    Camera,
    Menu,
}

impl ControllerAction {
    /// Action name passed to Godot's `shifter_button` signal.
    pub fn action_string(self) -> String {
        match self {
            ControllerAction::ShiftUp => "shift_up".into(),
            ControllerAction::ShiftDown => "shift_down".into(),
            ControllerAction::GearSet(gear) => format!("gear_set:{gear}"),
            ControllerAction::NavLeft => "nav_left".into(),
            ControllerAction::NavUp => "nav_up".into(),
            ControllerAction::NavRight => "nav_right".into(),
            ControllerAction::NavDown => "nav_down".into(),
            ControllerAction::Confirm => "confirm".into(),
            ControllerAction::Back => "back".into(),
            ControllerAction::Camera => "camera".into(),
            ControllerAction::Menu => "menu".into(),
        }
    }
}

/// Encodes the App Information message (`0x04`) sent after connecting.
pub fn encode_app_info(app_id: &str, app_version: &str, buttons: &[u8]) -> Vec<u8> {
    let id = &app_id.as_bytes()[..app_id.len().min(32)];
    let version = &app_version.as_bytes()[..app_version.len().min(32)];
    let mut out = Vec::with_capacity(5 + id.len() + version.len() + buttons.len());
    out.push(MSG_APP_INFO);
    out.push(APP_INFO_VERSION);
    out.push(id.len() as u8);
    out.extend_from_slice(id);
    out.push(version.len() as u8);
    out.extend_from_slice(version);
    out.push(buttons.len() as u8);
    out.extend_from_slice(buttons);
    out
}

/// Stateful parser for Button State notifications. Notifications carry the
/// changed button pairs; press edges (and changed analog gear selections) emit
/// actions once.
pub struct ControllerState {
    last: [u8; 256],
}

impl Default for ControllerState {
    fn default() -> Self {
        Self { last: [0; 256] }
    }
}

impl ControllerState {
    /// Processes one notification payload and returns the actions it triggers.
    pub fn process(&mut self, data: &[u8]) -> Vec<ControllerAction> {
        let mut actions = Vec::new();
        if data.first().copied() != Some(MSG_BUTTON_STATE) {
            return actions;
        }
        let mut pos = 1;
        while pos + 1 < data.len() {
            let id = data[pos];
            let state = data[pos + 1];
            pos += 2;
            let prev = self.last[id as usize];
            self.last[id as usize] = state;
            let action = if id == BTN_GEAR_SET {
                // 0x02..=0xFF is a 1-based gear position + 1; 0x00/0x01 are no-ops.
                (state >= 2 && state != prev).then(|| ControllerAction::GearSet(u16::from(state - 1)))
            } else {
                (state != 0 && prev == 0).then(|| digital_action(id)).flatten()
            };
            if let Some(action) = action {
                actions.push(action);
            }
        }
        actions
    }
}

fn digital_action(id: u8) -> Option<ControllerAction> {
    match id {
        BTN_SHIFT_UP => Some(ControllerAction::ShiftUp),
        BTN_SHIFT_DOWN => Some(ControllerAction::ShiftDown),
        BTN_UP => Some(ControllerAction::NavUp),
        BTN_DOWN => Some(ControllerAction::NavDown),
        BTN_LEFT => Some(ControllerAction::NavLeft),
        BTN_RIGHT => Some(ControllerAction::NavRight),
        BTN_CONFIRM => Some(ControllerAction::Confirm),
        BTN_BACK => Some(ControllerAction::Back),
        BTN_MENU => Some(ControllerAction::Menu),
        BTN_CAMERA => Some(ControllerAction::Camera),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn parse_app_info(data: &[u8]) -> (u8, String, String, Vec<u8>) {
        assert_eq!(data[0], MSG_APP_INFO);
        let version = data[1];
        let id_len = data[2] as usize;
        let id = String::from_utf8(data[3..3 + id_len].to_vec()).unwrap();
        let mut pos = 3 + id_len;
        let ver_len = data[pos] as usize;
        pos += 1;
        let ver = String::from_utf8(data[pos..pos + ver_len].to_vec()).unwrap();
        pos += ver_len;
        let count = data[pos] as usize;
        pos += 1;
        let buttons = data[pos..pos + count].to_vec();
        assert_eq!(pos + count, data.len());
        (version, id, ver, buttons)
    }

    #[test]
    fn app_info_message_fields() {
        let msg = encode_app_info("indora", "1.2.3", &SUPPORTED_BUTTONS);
        let (version, id, ver, buttons) = parse_app_info(&msg);
        assert_eq!(version, 1);
        assert_eq!(id, "indora");
        assert_eq!(ver, "1.2.3");
        assert_eq!(buttons, SUPPORTED_BUTTONS.to_vec());
    }

    #[test]
    fn shift_press_release_edges() {
        let mut state = ControllerState::default();
        assert_eq!(state.process(&[0x01, BTN_SHIFT_UP, 0x01]), vec![ControllerAction::ShiftUp]);
        assert_eq!(state.process(&[0x01, BTN_SHIFT_UP, 0x01]), vec![]);
        assert_eq!(state.process(&[0x01, BTN_SHIFT_UP, 0x00]), vec![]);
        assert_eq!(state.process(&[0x01, BTN_SHIFT_DOWN, 0x01]), vec![ControllerAction::ShiftDown]);
        assert_eq!(state.process(&[0x01, BTN_SHIFT_UP, 0x01]), vec![ControllerAction::ShiftUp]);
    }

    #[test]
    fn multiple_buttons_and_unknown_ids() {
        let mut state = ControllerState::default();
        // Shift Up + unknown training control (0x30) + Camera in one message.
        let actions = state.process(&[0x01, BTN_SHIFT_UP, 0x01, 0x30, 0x01, BTN_CAMERA, 0x01]);
        assert_eq!(actions, vec![ControllerAction::ShiftUp, ControllerAction::Camera]);
        let actions = state.process(&[0x01, BTN_CAMERA, 0x00, BTN_BACK, 0x01]);
        assert_eq!(actions, vec![ControllerAction::Back]);
        let actions = state.process(&[0x01, BTN_MENU, 0x01, BTN_CONFIRM, 0x01, BTN_UP, 0x01]);
        assert_eq!(
            actions,
            vec![ControllerAction::Menu, ControllerAction::Confirm, ControllerAction::NavUp]
        );
    }

    #[test]
    fn analog_gear_set_selection() {
        let mut state = ControllerState::default();
        // Value 0x0D = gear 12 (position + 1).
        assert_eq!(state.process(&[0x01, BTN_GEAR_SET, 0x0D]), vec![ControllerAction::GearSet(12)]);
        assert_eq!(state.process(&[0x01, BTN_GEAR_SET, 0x0D]), vec![]);
        assert_eq!(state.process(&[0x01, BTN_GEAR_SET, 0x02]), vec![ControllerAction::GearSet(1)]);
        assert_eq!(state.process(&[0x01, BTN_GEAR_SET, 0x01]), vec![]);
        assert_eq!(state.process(&[0x01, BTN_GEAR_SET, 0x00]), vec![]);
        assert_eq!(state.process(&[0x01, BTN_GEAR_SET, 0xFF]), vec![ControllerAction::GearSet(254)]);
    }

    #[test]
    fn malformed_and_other_messages_ignored() {
        let mut state = ControllerState::default();
        assert!(state.process(&[]).is_empty());
        assert!(state.process(&[0x02, 0x55, 0x01]).is_empty());
        assert!(state.process(&[0x01]).is_empty());
        // Odd trailing byte is ignored, complete pairs still work.
        assert_eq!(state.process(&[0x01, BTN_SHIFT_UP, 0x01, 0x99]), vec![ControllerAction::ShiftUp]);
        assert!(state.process(&[0x01, 0x99, 0x01]).is_empty());
    }

    #[test]
    fn action_names_match_godot_signals() {
        assert_eq!(ControllerAction::ShiftUp.action_string(), "shift_up");
        assert_eq!(ControllerAction::GearSet(17).action_string(), "gear_set:17");
        assert_eq!(ControllerAction::NavLeft.action_string(), "nav_left");
        assert_eq!(ControllerAction::Menu.action_string(), "menu");
    }
}
