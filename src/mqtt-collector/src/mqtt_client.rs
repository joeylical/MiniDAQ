use anyhow::Result;
use rumqttc::{AsyncClient, Event, EventLoop, MqttOptions, Outgoing, Packet};
use std::time::Duration;
use crate::config::MqttSettings;
use tokio_util::sync::CancellationToken;

pub struct MqttCollectorClient {
    client: AsyncClient,
}

impl MqttCollectorClient {
    pub fn new(settings: &MqttSettings) -> (Self, EventLoop) {
        let mut mqttoptions = MqttOptions::new(
            // pass reference of string
            &settings.client_id,
            &settings.host,
            // u16 implements Copy trait, so it can be used directly
            // the value of settings.port will be copied then passed to MqttOptions::new
            settings.port,
        );

        mqttoptions.set_keep_alive(Duration::from_secs(5));

        let (client, eventloop) = AsyncClient::new(mqttoptions, 10);

        // return value -> tuple(MqttCollectorClient, EventLoop)
        // Self: MqttCollectorClient
        // Self { client } ->
        // MqttCollectorClient {client: client}
        (Self { client }, eventloop)
    }

    pub fn clone_client(&self) -> AsyncClient {
        self.client.clone()
    }
}

pub async fn mqtt_task(settings: &MqttSettings, cancel_token: CancellationToken) -> Result<()> {
    let (_client, mut eventloop) = MqttCollectorClient::new(settings);

    'ev_loop: loop {
        // tokio::select! is a macro that accepts multiple async branches.
        // The futures in these branches should be cancellation-safe.
        // Cancellation-safety means a future can be dropped at any await point 
        // without causing data loss or inconsistent state.
        tokio::select!{
            // branches, select arms
            // '_' is wildcard pattern. it will be dropped at a time.
            _ = cancel_token.cancelled() => {
                println!("Mqtt task cancelled");
                break 'ev_loop;
            }
            // match eventloop.poll().await {
            res = eventloop.poll() => {
                match res {
                    // Ignore keep-alive heartbeats to keep logs clean
                    Ok(Event::Outgoing(Outgoing::PingReq) 
                        | Event::Incoming(Packet::PingResp)) => {}
                    Ok(notification) => {
                        println!("Notification = {notification:?}");
                    }
                    Err(e) => {
                        println!("Error = {e:?}");
                        break;
                    }
                }
            }
        }
    }

    Ok(())
}
