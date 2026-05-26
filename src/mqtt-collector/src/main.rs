use anyhow::Result;
use std::time::Duration;

mod config;
mod mqtt_client;

#[tokio::main]
async fn main() -> Result<()> {
    let settings = config::load_config()?;
    let mqtt_config = settings.mqtt.clone();

    println!("Loaded config: {settings:#?}");

    let cancel_token = tokio_util::sync::CancellationToken::new();
    let cancel_token_clone = cancel_token.clone();
    // main function may exit earlier than mqtt_client::mqtt_task
    // so it's necessary to use move block to move mqtt into the async task
    tokio::spawn(async move {
        if let Err(e) = mqtt_client::mqtt_task(&mqtt_config, cancel_token_clone).await {
            eprintln!("MQTT task error: {:?}", e);
        }
    });

    println!("mqtt client started");

    loop {
        tokio::time::sleep(Duration::from_secs(10)).await;
    }
}