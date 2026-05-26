use anyhow::Result;
use rumqttc::{AsyncClient, Event, LastWill, MqttOptions, Packet, QoS};
use std::time::Duration;
use tracing::info;

#[tokio::main]
async fn main() -> Result<()> {
    tracing_subscriber::fmt::init();

    info!("mqtt collector started");

    // MqttOptions::new参数为：客户端ID、服务器地址、端口
    // MqttOptions::new parameters are: client ID, server address, port
    let mut mqttoptions = MqttOptions::new("mqtt-server", "host.docker.internal", 1883);

    // LastWill::new参数为：主题、内容、服务质量、是否保留(Retain)
    // LastWill::new parameters are: topic, content, Quality of Service (QoS), whether to retain (Retain)
    // 作用是：当客户端异常/意外断开连接时，Broker 会自动发布 will 消息到该主题
    // The effect is: when the client disconnects abnormally/unexpectedly, the Broker will automatically publish the will message to this topic
    // 遗言在连接建立(CONNECT)时就已经发给了 Server，由 Server 暂存，并在检测到连接异常断开时触发发布
    // The last will has already been sent to the Server when the connection is established (CONNECT), temporarily stored by the Server, and triggers publishing when detecting that the connection is abnormally disconnected
    // 这里的 retain flag 为 false，表示遗言发布后，Broker 不会保留该消息（新订阅该主题的客户端不会收到旧的遗言）
    // The retain flag here is false, indicating that after the last will is published, the Broker will not retain this message (clients newly subscribing to this topic will not receive the old last will)
    let will = LastWill::new("hello/world", "good bye", QoS::AtMostOnce, false);

    mqttoptions
        .set_keep_alive(Duration::from_secs(5))
        .set_last_will(will);

    let (client, mut eventloop) = AsyncClient::new(mqttoptions, 10);

    // tokio::spawn 的参数是一个 Future（代表后台运行的异步任务）
    // The parameter of tokio::spawn is a Future (representing an asynchronous task running in the background)
    // 比如可以直接传入异步函数调用：tokio::spawn(publish(client));
    // For example, you can directly pass an asynchronous function call: tokio::spawn(publish(client));
    // 也可以传入一个异步块（async block）
    // or you can pass an async block

    // 因为需要写多行异步逻辑，所以这里用 async block。
    // Because we need to write multiple lines of asynchronous logic, so we use an async block here.
    // 异步块需要获取 client 的所有权，所以使用 move 关键字。
    // The async block needs to acquire the ownership of client, so we use the move keyword.
    // .await 会非阻塞地挂起当前任务，等待异步操作完成，等效于其他语言的 await
    // .await will non-blockingly suspend the current task, waiting for the asynchronous operation to complete, equivalent to await in other languages
    tokio::spawn(async move { for i in 0..10 {
        client.publish("hello/world", QoS::AtLeastOnce, false, vec![i; i as usize]).await.unwrap();
        tokio::time::sleep(Duration::from_millis(1000)).await;
    }});

    let mut i = 0usize;
    loop {
        // eventloop.poll().await 返回 Result<Event, ConnectionError>。
        // eventloop.poll().await returns Result<Event, ConnectionError>.
        // Rust 采用 Result 显式处理错误（非隐式抛出异常）。通过 match 模式匹配进行处理：
        // Rust adopts Result to explicitly handle errors (not implicitly throwing exceptions). It is processed through match pattern matching:
        // 1. 穷尽性检查：编译器强制要求必须处理所有可能性（Ok 和 Err），不能遗漏，确保运行时安全。
        // 1. Exhaustiveness check: The compiler enforces that all possibilities (Ok and Err) must be handled, and cannot be omitted, ensuring runtime safety.
        // 2. 解构与值绑定：匹配的同时将包裹在 Ok/Err 内部的数据提取（解构）出来绑定到局部变量。
        // 2. Destructuring and value binding: While matching, extract (destructure) the data wrapped inside Ok/Err out and bind it to a local variable.
        // 3. 顺序匹配：match 自上而下匹配，一旦匹配成功即执行对应分支并忽略后续分支。
        // 3. Sequential matching: match matches from top to bottom, once a match succeeds it executes the corresponding branch and ignores subsequent branches.
        match eventloop.poll().await {
            // 1. 精确匹配（多层嵌套解构）：从外到内连续剥离 Result -> Event -> Packet 三层，
            //    过滤出 Incoming Publish 报文，并将最内层数据绑定到局部变量 publish。
            // 1. Precise matching (multi-layer nested destructuring): continuously peeling off three layers from outside to inside: Result -> Event -> Packet,
            //    filtering out the Incoming Publish packet, and binding the innermost data to the local variable publish.
            Ok(Event::Incoming(Packet::Publish(publish))) => {
                println!(
                    "{i}. Publish topic={} payload={:?}",
                    publish.topic, publish.payload
                );
                i += 1;
            }
            // 2. 通用匹配（兜底分支）：若不是 Publish 报文，其他所有成功的 MQTT 事件（如心跳、确认等）都掉入此分支，并将 Event 绑定到 notif。
            // 2. General matching (fallback branch): if it is not a Publish packet, all other successful MQTT events (such as ping, acknowledgement etc.) fall into this branch, and bind the Event to notif.
            Ok(notif) => {
                println!("{i}. Notification = {notif:?}");
                i += 1;
            }
            // 3. 错误匹配：如果轮询发生连接/网络错误，则匹配到 Err，并将错误对象绑定到 e，打印后退出循环。
            // 3. Error matching: if a connection/network error occurs during polling, it matches Err, and binds the error object to e, printing it then breaking the loop.
            Err(e) => {
                println!("{i}. Error = {e:?}");
                break;
            }
        }
    }

    println!("Done with the stream!!");

    Ok(())
}

async fn publish(client: AsyncClient) -> Result<()> {
    tokio::time::sleep(Duration::from_secs(1)).await;
    client.subscribe("hello/+/world", QoS::AtMostOnce).await?;

    for i in 0..10_usize {
        let payload = vec![1; i];
        let topic = format!("hello/{i}/world");
        let qos = QoS::AtLeastOnce;

        client.publish(topic, qos, true, payload).await?;
    }

    tokio::time::sleep(Duration::from_secs(1)).await;
    Ok(())
}
