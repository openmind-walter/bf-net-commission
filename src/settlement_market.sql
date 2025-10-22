create table closed_markets (market_id varchar(255) UNIQUE);

CREATE OR REPLACE FUNCTIOn process_net_commission_batch(IN p_wallet_id bigint, IN p_provider character varying, IN p_market_id market_id)
 LANGUAGE plpgsql
  RETURNS numeric
AS $procedure$
DECLARE
    v_wallet_id BIGINT;
    v_profit NUMERIC;
    v_placebet_id BIGINT;
    v_bet_id BIGINT;
    v_commission NUMERIC;
    v_timestamp TIMESTAMP := clock_timestamp();
    v_updated_placebet_ids BIGINT[];
    v_count INTEGER;
BEGIN
    RAISE NOTICE 'Processing batch: %, %, %', p_wallet_id, p_provider, p_market_id;

    WITH updated_settlements AS (
        UPDATE bf_settlement
        SET process = 'Y'
        WHERE provider = p_provider
        AND market_id = p_market_id
        AND wallet_id = p_wallet_id
        AND process = 'N'
        RETURNING bf_placebet_id
    )
    SELECT ARRAY_AGG(bf_placebet_id), COUNT(bf_placebet_id) 
    INTO v_updated_placebet_ids, v_count
    FROM updated_settlements;

    IF v_updated_placebet_ids IS NULL OR v_count = 0 THEN
        RAISE NOTICE 'No updates for provider % and market %', p_provider, p_market_id;
        RETURN 0;
    END IF;


    RAISE NOTICE 'Count %', v_count;
    SELECT 
        wallet_id,
        MIN(vmw.id),
        MAX(vmw.id),
        SUM(vmw.settled_amount)
    INTO 
        v_wallet_id,
        v_placebet_id,
        v_bet_id,
        v_profit
    FROM get_market_wise_bets(v_wallet_id, p_provider, p_market_id ) vmw
    WHERE vmw.id = ANY(v_updated_placebet_ids)
    GROUP BY wallet_id;

    IF v_profit IS NULL OR v_profit <= 0 THEN
        RAISE NOTICE 'No positive profit for provider % and market %', p_provider, p_market_id;
        RETURN;
    END IF;


    RAISE NOTICE 'Processing wallet % with profit %', v_wallet_id, v_profit;

    PERFORM distribute_commission(v_profit, v_placebet_id);

    INSERT INTO debit_credit (
        wallet_id, amount, bet_id, type, 
        ex_rate, created_on, settled_on, 
        bet_wallet_id, description
    )
    SELECT 
        wallet_id, distribution, placebet_id, 'commission',
        ex_rate, v_timestamp, v_timestamp,
        v_wallet_id, v_profit::VARCHAR
    FROM bet_risk_commission
    WHERE placebet_id = v_placebet_id 
    AND kind = 'C' 
    AND distribution IS NOT NULL;

    SELECT SUM(COALESCE(distribution, 0))
    INTO v_commission
    FROM bet_risk_commission
    WHERE placebet_id = v_placebet_id 
    AND kind = 'C' 
    AND distribution IS NOT NULL;

    IF v_commission > 0 THEN
        INSERT INTO debit_credit (
            wallet_id, amount, bet_id, type,
            created_on, settled_on, description
        )
        VALUES (
            v_wallet_id, -v_commission, v_bet_id, 'commission',
            v_timestamp, v_timestamp, v_profit::VARCHAR
        );
    END IF;

    DELETE FROM net_commission_log 
    WHERE provider = p_provider 
    AND market_id = p_market_id;

    RAISE NOTICE 'Completed batch: %, %, %', v_wallet_id, p_provider, p_market_id;    
    RETURN 1;
END;
$procedure$ ;
