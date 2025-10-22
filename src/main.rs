use anyhow::Result;
use bf_common_utils::get_bf_auth::make_request;
use reqwest::Method;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tracing::{info};
use std::{collections::HashMap, env, process};
use dotenv::dotenv;

#[derive(Debug, Serialize, Clone, Deserialize)]
struct SettlementRecord {
    WALLET_ID: i64,
    PROVIDER: String,
    MARKET_ID: String,
}

fn parse_settlement_records(parsed_json: Value) -> Vec<SettlementRecord> {
    if let Some(result_array) = parsed_json["result"].as_array() {
        result_array
            .iter()
            .filter_map(|entry| serde_json::from_value(entry.clone()).ok())
            .collect()
    } else {
        Vec::new()
    }
}

#[tokio::main]
async fn main() -> Result<()> {
    dotenv().ok();
    tracing_subscriber::fmt::init();
    let api_server_url = env::var("API_SERVER_URL")?;

    info!("Starting commission processor...");

    loop {
        info!("Fetching settlements...");

        let settlement_rcds = api_server(
            &format!("{}/v2/api/bf_settlement/commission", api_server_url),
            json!({}),
            Method::GET,
        ).await;

        let sr: Vec<SettlementRecord> = parse_settlement_records(settlement_rcds);

        if sr.is_empty() {
            info!("No markets to process, waiting 5 seconds...");
            tokio::time::sleep(std::time::Duration::from_secs(5)).await;
            continue;
        }
        info!("Found {} unprocessed settlements", sr.len());
        for settlement in sr {
            let r = api_server(
                &format!("{}/v2/api/bf_settlement/commission", api_server_url),
                serde_json::to_value(&settlement).unwrap(),
                Method::POST,
            ).await;
            info!("Processed settlement: {:?}", r);
            if r["status"] == "error" {
                info!("Error processing settlement: {:?}", r);
                std::process::exit(1);
            }
        }
        let _ = api_server(
            &format!("{}/v2/api/bf_settlement/removed_processed_markets", api_server_url),
            json!({}),
            Method::POST,
        ).await;
        

    }    
}

fn get_headers() -> HashMap<String, String> {
    let mut headers = HashMap::new();
    headers.insert("Content-Type".to_string(), "application/json".to_string());
    headers
}

async fn api_server(endpoint: &str, data: Value, method: Method) -> Value {
    match make_request::<Value>(endpoint, method, Some(data.clone()), Some(get_headers())).await {
        Ok(response) => {
            if let Some(json) = response.json {
                json
            } else {
                println!("{} {}", endpoint, data);
                eprintln!("Status: {}", response.status);
                json!({})
            }
        }
        Err(e) => {
            eprintln!("Error: {}", e);
            json!({})
        }
    }
}
