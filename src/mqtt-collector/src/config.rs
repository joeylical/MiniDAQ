use anyhow::Result;
use config::{Config, Environment, File};
use serde::Deserialize;

#[derive(Debug, Deserialize, Clone)]
pub struct Settings {
    pub mqtt: MqttSettings,
}

#[derive(Debug, Deserialize, Clone)]
pub struct MqttSettings {
    pub host: String,
    pub port: u16,
    pub client_id: String,
}

pub fn load_config() -> Result<Settings> {
    let cfg = Config::builder()
        .add_source(File::with_name("config/default").required(true))
        .add_source(File::with_name("config/local").required(false))
        .add_source(Environment::with_prefix("MINIDAQ").separator("_"))
        .build()?;
    Ok(cfg.try_deserialize()?)
}