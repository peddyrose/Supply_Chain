

/* ============================================================================
   Q1. WHAT IS OUR OTIF RATE, AND WHERE IS IT WEAKEST?
   ============================================================================ */

-- 1a. Overall
SELECT
    COUNT(*) AS shipments,
    CAST(100.0 * AVG(CAST(on_time_flag AS FLOAT)) AS DECIMAL(5,2)) AS on_time_pct,
    CAST(100.0 * AVG(CAST(in_full_flag AS FLOAT)) AS DECIMAL(5,2)) AS in_full_pct,
    CAST(100.0 * AVG(CAST(otif_flag    AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct
FROM [fact shipment];

-- 1b. By carrier, mode and service tier (worst first)
SELECT
    c.carrier_name,
    c.transit_mode,
    c.service_tier,
    COUNT(*) AS shipments,
    CAST(100.0 * AVG(CAST(fs.on_time_flag AS FLOAT)) AS DECIMAL(5,2)) AS on_time_pct,
    CAST(100.0 * AVG(CAST(fs.in_full_flag AS FLOAT)) AS DECIMAL(5,2)) AS in_full_pct,
    CAST(100.0 * AVG(CAST(fs.otif_flag    AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct
FROM [fact shipment] fs
JOIN [carriers] c ON fs.carrier_id = c.carrier_id
GROUP BY c.carrier_name, c.transit_mode, c.service_tier
ORDER BY otif_pct ASC;

-- 1c. By lane (lanes with at least 30 shipments, worst first)
SELECT TOP 20
    l.lane_id,
    l.origin_node,
    l.destination_node,
    l.transit_mode,
    COUNT(*) AS shipments,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct
FROM [fact shipment] fs
JOIN [lanes] l ON fs.lane_id = l.lane_id
GROUP BY l.lane_id, l.origin_node, l.destination_node, l.transit_mode
HAVING COUNT(*) >= 30
ORDER BY otif_pct ASC;

-- 1d. Monthly trend
SELECT
    DATEFROMPARTS(YEAR(ship_date), MONTH(ship_date), 1) AS ship_month,
    COUNT(*) AS shipments,
    CAST(100.0 * AVG(CAST(otif_flag AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct
FROM [fact shipment]
GROUP BY DATEFROMPARTS(YEAR(ship_date), MONTH(ship_date), 1)
ORDER BY ship_month;


/* ============================================================================
   Q2. WHICH CARRIERS AND TRANSIT MODES PERFORM BEST ON DELAY AND COST?
   ============================================================================ */

-- 2a. By carrier
SELECT
    c.carrier_name,
    c.transit_mode,
    c.service_tier,
    COUNT(*)                                         AS shipments,
    CAST(AVG(CAST(fs.Delay_Days AS FLOAT)) AS DECIMAL(8,2))           AS avg_delay_days,
    CAST(AVG(CAST(fs.Actual_transit_days AS FLOAT)) AS DECIMAL(8,2))  AS avg_transit_days,
    CAST(100 * AVG(CAST(fs.defect_rate_pct AS FLOAT)) AS DECIMAL(8,3))      AS avg_defect_rate_pct,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2))    AS otif_pct,
    CAST(SUM(fs.freight_cost_usd) AS DECIMAL(18,2))                   AS total_freight_cost_usd,
    CAST(SUM(fs.freight_cost_usd) / NULLIF(SUM(fs.shipment_weight_kg), 0) AS DECIMAL(10,4)) AS freight_cost_per_kg
FROM [fact shipment] fs
JOIN [carriers] c ON fs.carrier_id = c.carrier_id
GROUP BY c.carrier_name, c.transit_mode, c.service_tier
ORDER BY freight_cost_per_kg ASC;

-- 2b. By transit mode
SELECT
    c.transit_mode,
    COUNT(*) AS shipments,
    CAST(AVG(CAST(fs.Delay_Days AS FLOAT)) AS DECIMAL(8,2))           AS avg_delay_days,
    CAST(AVG(CAST(fs.Actual_transit_days AS FLOAT)) AS DECIMAL(8,2))  AS avg_transit_days,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2))    AS otif_pct,
    CAST(SUM(fs.freight_cost_usd) / NULLIF(SUM(fs.shipment_weight_kg), 0) AS DECIMAL(10,4)) AS freight_cost_per_kg
FROM [fact shipment] fs
JOIN [carriers] c ON fs.carrier_id = c.carrier_id
GROUP BY c.transit_mode
ORDER BY freight_cost_per_kg;


/* ============================================================================
   Q3. WHICH LANES ARE THE RISKIEST?
   ============================================================================ */

-- 3a. Lane risk ranking (lanes with at least 30 shipments)
SELECT TOP 25
    l.lane_id,
    l.origin_node,
    l.origin_country_code,
    l.destination_node,
    l.destination_country_code,
    l.transit_mode,
    COUNT(*) AS shipments,
    CAST(AVG(CAST(fs.Delay_Days AS FLOAT)) AS DECIMAL(8,2))        AS avg_delay_days,
    CAST(100.0 * AVG(CASE WHEN fs.Delay_Days > 0 THEN 1.0 ELSE 0 END) AS DECIMAL(5,2)) AS pct_shipments_delayed,
    CAST(100.0 * (1 - AVG(CAST(fs.otif_flag AS FLOAT))) AS DECIMAL(5,2)) AS otif_failure_pct,
    CAST(100*AVG(CAST(fs.defect_rate_pct AS FLOAT)) AS DECIMAL(8,3))   AS avg_defect_rate_pct
FROM [fact shipment] fs
JOIN [lanes] l ON fs.lane_id = l.lane_id
GROUP BY l.lane_id, l.origin_node, l.origin_country_code,
         l.destination_node, l.destination_country_code, l.transit_mode
HAVING COUNT(*) >= 30
ORDER BY otif_failure_pct DESC, avg_delay_days DESC;

-- 3b. Country to country view
SELECT
    l.origin_country_code,
    l.destination_country_code,
    COUNT(*) AS shipments,
    CAST(AVG(CAST(fs.Delay_Days AS FLOAT)) AS DECIMAL(8,2)) AS avg_delay_days,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct
FROM [fact shipment] fs
JOIN [lanes] l ON fs.lane_id = l.lane_id
GROUP BY l.origin_country_code, l.destination_country_code
ORDER BY otif_pct ASC;


/* ============================================================================
   Q4. HOW DID DISRUPTION EVENTS AFFECT DELIVERY AND COST?
   ============================================================================ */

-- 4a. Disrupted versus normal shipments
SELECT
    CASE WHEN disruption_event_id IS NULL THEN 'Normal' ELSE 'Disrupted' END AS shipment_type,
    COUNT(*) AS shipments,
    CAST(AVG(CAST(Delay_Days AS FLOAT)) AS DECIMAL(8,2)) AS avg_delay_days,
    CAST(100.0 * AVG(CASE WHEN Delay_Days > 0 THEN 1.0 ELSE 0 END) AS DECIMAL(5,2)) AS pct_delayed,
    CAST(100.0 * AVG(CAST(otif_flag AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct,
    CAST(SUM(freight_cost_usd) / NULLIF(SUM(shipment_weight_kg), 0) AS DECIMAL(10,4)) AS freight_cost_per_kg
FROM [fact shipment]
GROUP BY CASE WHEN disruption_event_id IS NULL THEN 'Normal' ELSE 'Disrupted' END;

-- 4b. Event by event: stated impact versus what actually happened
WITH baseline AS (
    SELECT
        100.0 * AVG(CASE WHEN Delay_Days > 0 THEN 1.0 ELSE 0 END)          AS base_pct_delayed,
        SUM(freight_cost_usd) / NULLIF(SUM(shipment_weight_kg), 0)          AS base_cost_per_kg
    FROM [fact shipment]
    WHERE disruption_event_id IS NULL
)
SELECT
    de.event_id,
    de.event_name,
    de.event_type,
    de.start_date,
    de.end_date,
    COUNT(*) AS shipments_affected,
    CAST(AVG(CAST(fs.Delay_Days AS FLOAT)) AS DECIMAL(8,2)) AS avg_delay_days,
    MAX(fs.Delay_Days)      AS max_observed_delay_days,
    de.max_extra_delay_days AS stated_max_extra_delay_days,
    CAST(100.0 * AVG(CASE WHEN fs.Delay_Days > 0 THEN 1.0 ELSE 0 END) - b.base_pct_delayed AS DECIMAL(6,2)) AS observed_delay_pct_uplift,
    de.delay_probability_uplift  AS stated_delay_probability_uplift,
    CAST(100.0 * (SUM(fs.freight_cost_usd) / NULLIF(SUM(fs.shipment_weight_kg), 0) / b.base_cost_per_kg - 1) AS DECIMAL(6,2)) AS observed_freight_uplift_pct,
    de.freight_rate_uplift        AS stated_freight_rate_uplift,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct
FROM [fact shipment] fs
JOIN [disruption events] de ON fs.disruption_event_id = de.event_id
CROSS JOIN baseline b
GROUP BY de.event_id, de.event_name, de.event_type, de.start_date, de.end_date,
         de.max_extra_delay_days, de.delay_probability_uplift, de.freight_rate_uplift,
         b.base_pct_delayed, b.base_cost_per_kg
ORDER BY avg_delay_days DESC;

-- 4c. By event type
SELECT
    de.event_type,
    COUNT(*) AS shipments_affected,
    CAST(AVG(CAST(fs.Delay_Days AS FLOAT)) AS DECIMAL(8,2)) AS avg_delay_days,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct,
    CAST(SUM(fs.freight_cost_usd) / NULLIF(SUM(fs.shipment_weight_kg), 0) AS DECIMAL(10,4)) AS freight_cost_per_kg
FROM [fact shipment] fs
JOIN [disruption events] de ON fs.disruption_event_id = de.event_id
GROUP BY de.event_type
ORDER BY avg_delay_days DESC;


/* ============================================================================
   Q5. HOW RELIABLE ARE SUPPLIERS AGAINST THEIR PROMISED LEAD TIMES?
   ============================================================================ */

-- 5a. Supplier scorecard
SELECT
    s.supplier_id,
    s.supplier_name,
    s.supplier_country_code,
    s.supplier_tier,
    s.primary_category,
    COUNT(*) AS delivered_shipments,
    AVG(CAST(po.promised_lead_time_days AS FLOAT))                                   AS avg_promised_lead_days,
    AVG(CAST(DATEDIFF(DAY, po.order_date, fs.actual_delivery_ts) AS FLOAT))          AS avg_actual_lead_days,
    AVG(CAST(DATEDIFF(DAY, po.promised_delivery, fs.actual_delivery_ts) AS FLOAT))   AS avg_days_vs_promise,
    CAST(100.0 * AVG(CASE WHEN CAST(fs.actual_delivery_ts AS DATE) > CAST(po.promised_delivery AS DATE)
                          THEN 1.0 ELSE 0 END) AS DECIMAL(5,2))                      AS pct_late_vs_promise,
    CAST(100.0 * AVG(CAST(fs.Fill_Rate AS FLOAT)) AS DECIMAL(6,2))                   AS avg_fill_rate_pct
FROM [fact shipment] fs
JOIN [Purchase Order] po ON fs.po_number = po.po_number
JOIN [suppliers] s       ON po.supplier_id = s.supplier_id
WHERE fs.actual_delivery_ts IS NOT NULL
GROUP BY s.supplier_id, s.supplier_name, s.supplier_country_code, s.supplier_tier, s.primary_category
HAVING COUNT(*) >= 20
ORDER BY pct_late_vs_promise DESC;
-- Note: if Fill_Rate is stored as a ratio (0 to 1) the *100 above gives a percent.
-- If it is already a percent, remove the 100.0 *.

-- 5b. By supplier country
SELECT
    s.supplier_country_code,
    COUNT(*) AS delivered_shipments,
    AVG(CAST(DATEDIFF(DAY, po.promised_delivery, fs.actual_delivery_ts) AS FLOAT)) AS avg_days_vs_promise,
    CAST(100.0 * AVG(CASE WHEN CAST(fs.actual_delivery_ts AS DATE) > CAST(po.promised_delivery AS DATE)
                          THEN 1.0 ELSE 0 END) AS DECIMAL(5,2)) AS pct_late_vs_promise
FROM [fact shipment] fs
JOIN [Purchase Order] po ON fs.po_number = po.po_number
JOIN [suppliers] s       ON po.supplier_id = s.supplier_id
WHERE fs.actual_delivery_ts IS NOT NULL
GROUP BY s.supplier_country_code
ORDER BY pct_late_vs_promise DESC;


/* ============================================================================
   Q6. DO SUPPLIER TIER, PAYMENT TERMS AND TENURE RELATE TO PERFORMANCE?
   ============================================================================ */

-- 6a. By supplier tier
SELECT
    s.supplier_tier,
    COUNT(DISTINCT s.supplier_id) AS suppliers,
    COUNT(*) AS shipments,
    CAST(100.0 * AVG(CAST(fs.Fill_Rate AS FLOAT)) AS DECIMAL(6,2))       AS avg_fill_rate_pct,
    CAST(AVG(CAST(fs.defect_rate_pct AS FLOAT)) AS DECIMAL(8,3))         AS avg_defect_rate_pct,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2))       AS otif_pct,
    CAST(100.0 * AVG(CASE WHEN CAST(fs.actual_delivery_ts AS DATE) > CAST(po.promised_delivery AS DATE)
                          THEN 1.0 ELSE 0 END) AS DECIMAL(5,2))          AS pct_late_vs_promise
FROM [fact shipment] fs
JOIN [Purchase Order] po ON fs.po_number = po.po_number
JOIN [suppliers] s       ON po.supplier_id = s.supplier_id
WHERE fs.actual_delivery_ts IS NOT NULL
GROUP BY s.supplier_tier
ORDER BY s.supplier_tier;

-- 6b. By payment terms
SELECT
    s.payment_terms_days,
    COUNT(DISTINCT s.supplier_id) AS suppliers,
    COUNT(*) AS shipments,
    CAST(100.0 * AVG(CAST(fs.Fill_Rate AS FLOAT)) AS DECIMAL(6,2))       AS avg_fill_rate_pct,
    CAST(AVG(CAST(fs.defect_rate_pct AS FLOAT)) AS DECIMAL(8,3))         AS avg_defect_rate_pct,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2))       AS otif_pct
FROM [fact shipment] fs
JOIN [Purchase Order] po ON fs.po_number = po.po_number
JOIN [suppliers] s       ON po.supplier_id = s.supplier_id
GROUP BY s.payment_terms_days
ORDER BY s.payment_terms_days;

-- 6c. By tenure at the time of the order (years since onboarding)
SELECT
    CASE
        WHEN DATEDIFF(YEAR, s.onboarding_date, po.order_date) < 1 THEN '0-1 years'
        WHEN DATEDIFF(YEAR, s.onboarding_date, po.order_date) < 3 THEN '1-3 years'
        WHEN DATEDIFF(YEAR, s.onboarding_date, po.order_date) < 5 THEN '3-5 years'
        ELSE '5+ years'
    END AS supplier_tenure,
    COUNT(*) AS shipments,
    CAST(100.0 * AVG(CAST(fs.Fill_Rate AS FLOAT)) AS DECIMAL(6,2)) AS avg_fill_rate_pct,
    CAST(AVG(CAST(fs.defect_rate_pct AS FLOAT)) AS DECIMAL(8,3))   AS avg_defect_rate_pct,
    CAST(100.0 * AVG(CAST(fs.otif_flag AS FLOAT)) AS DECIMAL(5,2)) AS otif_pct
FROM [fact shipment] fs
JOIN [Purchase Order] po ON fs.po_number = po.po_number
JOIN [suppliers] s       ON po.supplier_id = s.supplier_id
GROUP BY CASE
        WHEN DATEDIFF(YEAR, s.onboarding_date, po.order_date) < 1 THEN '0-1 years'
        WHEN DATEDIFF(YEAR, s.onboarding_date, po.order_date) < 3 THEN '1-3 years'
        WHEN DATEDIFF(YEAR, s.onboarding_date, po.order_date) < 5 THEN '3-5 years'
        ELSE '5+ years'
    END
ORDER BY MIN(DATEDIFF(YEAR, s.onboarding_date, po.order_date));


/* ============================================================================
   Q7. WHICH WAREHOUSES AND SKUs ARE AT HIGHEST STOCKOUT RISK?
   ============================================================================ */

-- 7a. By warehouse
SELECT
    w.warehouse_code,
    w.city,
    w.region,
    w.facility_type,
    COUNT(*) AS sku_months,
    CAST(100.0 * AVG(CAST(im.stockout_flag AS FLOAT)) AS DECIMAL(5,2))             AS stockout_rate_pct,
    CAST(100.0 * AVG(CAST(im.below_safety_stock_flag AS FLOAT)) AS DECIMAL(5,2))   AS below_safety_pct,
    SUM(im.units_unmet)                                                            AS total_units_unmet,
    CAST(100.0 * SUM(im.units_unmet) / NULLIF(SUM(im.units_demanded), 0) AS DECIMAL(6,2)) AS unmet_pct_of_demand
FROM [inventory monthly] im
JOIN [warehouses] w ON im.warehouse_code = w.warehouse_code
GROUP BY w.warehouse_code, w.city, w.region, w.facility_type
ORDER BY stockout_rate_pct DESC;

-- 7b. By product category
SELECT
    p.product_category,
    COUNT(*) AS sku_months,
    CAST(100.0 * AVG(CAST(im.stockout_flag AS FLOAT)) AS DECIMAL(5,2)) AS stockout_rate_pct,
    SUM(im.units_unmet) AS total_units_unmet,
    CAST(100.0 * SUM(im.units_unmet) / NULLIF(SUM(im.units_demanded), 0) AS DECIMAL(6,2)) AS unmet_pct_of_demand
FROM [inventory monthly] im
JOIN [products] p ON im.sku_id = p.sku_id
GROUP BY p.product_category
ORDER BY stockout_rate_pct DESC;



-- 7c. Top 20 SKU and warehouse pairs by unmet demand

SELECT
    p.product_category,
    COUNT(*) AS sku_months,
    CAST(100.0 * AVG(CAST(im.stockout_flag AS bigint )) AS DECIMAL(5,2)) AS stockout_rate_pct,
    SUM(im.units_unmet) AS total_units_unmet,
    CAST(100.0 * SUM(im.units_unmet) / NULLIF(SUM(im.units_demanded), 0) AS DECIMAL(6,2)) AS unmet_pct_of_demand
FROM [inventory monthly] im
JOIN [products] p
    ON CAST(ROUND(im.sku_id, 0) AS BIGINT) = p.sku_id
GROUP BY p.product_category
ORDER BY stockout_rate_pct DESC;

SELECT TOP 20
    im.sku_id,
    p.product_category,
    im.warehouse_code,
    SUM(im.units_unmet) AS total_units_unmet,
    SUM(CAST(im.stockout_flag AS INT)) AS months_in_stockout,
    CAST(AVG(CAST(im.days_of_cover AS FLOAT)) AS DECIMAL(8,1)) AS avg_days_of_cover
FROM [inventory monthly] im
JOIN [products] p ON im.sku_id = p.sku_id
GROUP BY im.sku_id, p.product_category, im.warehouse_code
ORDER BY total_units_unmet DESC;

-- 7d. Monthly trend
SELECT
    im.snapshot_month,
    CAST(100.0 * AVG(CAST(im.stockout_flag AS FLOAT)) AS DECIMAL(5,2)) AS stockout_rate_pct,
    SUM(im.units_unmet) AS total_units_unmet
FROM [inventory monthly] im
GROUP BY im.snapshot_month
ORDER BY im.snapshot_month;


/* ============================================================================
   Q8. WHERE ARE WE OVERSTOCKED AND PAYING TOO MUCH TO HOLD INVENTORY?
   ============================================================================ */

-- 8a. SKU and warehouse pairs with high cover and high holding cost
DECLARE @cover_threshold INT = 90;   -- days of cover treated as excessive

SELECT TOP 25
    im.sku_id,
    p.product_category,
    im.warehouse_code,
    CAST(AVG(CAST(im.days_of_cover AS FLOAT)) AS DECIMAL(8,1))    AS avg_days_of_cover,
    CAST(AVG(CAST(im.stock_on_hand AS FLOAT)) AS DECIMAL(12,1))   AS avg_stock_on_hand,
    CAST(AVG(CAST(im.safety_stock AS FLOAT)) AS DECIMAL(12,1))    AS avg_safety_stock,
    CAST(AVG(CAST(im.stock_on_hand AS FLOAT)) - AVG(CAST(im.safety_stock AS FLOAT)) AS DECIMAL(12,1)) AS avg_excess_over_safety,
    CAST(SUM(im.holding_cost_usd) AS DECIMAL(18,2))               AS total_holding_cost_usd,
    p.shelf_life_days,
    CASE WHEN AVG(CAST(im.days_of_cover AS FLOAT)) > p.shelf_life_days
         THEN 'Expiry risk' ELSE 'OK' END                         AS shelf_life_check
FROM [inventory monthly] im
JOIN [products] p ON im.sku_id = p.sku_id
GROUP BY im.sku_id, p.product_category, im.warehouse_code, p.shelf_life_days
HAVING AVG(CAST(im.days_of_cover AS FLOAT)) > @cover_threshold
ORDER BY total_holding_cost_usd DESC;

-- 8b. Holding cost by category and warehouse
SELECT
    p.product_category,
    w.warehouse_code,
    w.city,
    CAST(SUM(im.holding_cost_usd) AS DECIMAL(18,2)) AS total_holding_cost_usd,
    CAST(AVG(CAST(im.days_of_cover AS FLOAT)) AS DECIMAL(8,1)) AS avg_days_of_cover
FROM [inventory monthly] im
JOIN [products] p   ON im.sku_id = p.sku_id
JOIN [warehouses] w ON im.warehouse_code = w.warehouse_code
GROUP BY p.product_category, w.warehouse_code, w.city
ORDER BY total_holding_cost_usd DESC;


-- 8c. SKUs that are both stocking out somewhere and overstocked elsewhere
DECLARE @cover_threshold INT = 90;   -- days of cover treated as excessive

SELECT
    im.sku_id,
    SUM(CASE WHEN im.stockout_flag = 1 THEN 1 ELSE 0 END)        AS stockout_sku_months,
    SUM(CASE WHEN im.days_of_cover > @cover_threshold THEN 1 ELSE 0 END) AS overstock_sku_months
FROM [inventory monthly] im
GROUP BY im.sku_id
HAVING SUM(CASE WHEN im.stockout_flag = 1 THEN 1 ELSE 0 END) > 0
   AND SUM(CASE WHEN im.days_of_cover > @cover_threshold THEN 1 ELSE 0 END) > 0
ORDER BY stockout_sku_months DESC;


/* ============================================================================
   Q9. HOW DO MARKET CONDITIONS DRIVE FREIGHT COST?
   ============================================================================ */

-- 9a. Monthly freight cost against market indices
WITH monthly AS (
    SELECT
        DATEFROMPARTS(YEAR(fs.ship_date), MONTH(fs.ship_date), 1) AS ship_month,
        SUM(fs.freight_cost_usd) / NULLIF(SUM(fs.shipment_weight_kg), 0) AS freight_cost_per_kg
    FROM [fact shipment] fs
    GROUP BY DATEFROMPARTS(YEAR(fs.ship_date), MONTH(fs.ship_date), 1)
)
SELECT
    m.ship_month,
    CAST(m.freight_cost_per_kg AS DECIMAL(10,4)) AS freight_cost_per_kg,
    mi.fuel_price_index,
    mi.container_freight_index
FROM monthly m
JOIN [market indicators] mi ON CAST(mi.[month] AS DATE) = m.ship_month
ORDER BY m.ship_month;

-- 9b. Pearson correlation (SQL Server has no built-in CORR function)
WITH monthly AS (
    SELECT
        DATEFROMPARTS(YEAR(fs.ship_date), MONTH(fs.ship_date), 1) AS ship_month,
        SUM(fs.freight_cost_usd) / NULLIF(SUM(fs.shipment_weight_kg), 0) AS y
    FROM [fact shipment] fs
    GROUP BY DATEFROMPARTS(YEAR(fs.ship_date), MONTH(fs.ship_date), 1)
),
joined AS (
    SELECT
        CAST(m.y AS FLOAT)                         AS y,
        CAST(mi.fuel_price_index AS FLOAT)         AS fuel,
        CAST(mi.container_freight_index AS FLOAT)  AS container
    FROM monthly m
    JOIN [market indicators] mi ON CAST(mi.[month] AS DATE) = m.ship_month
),
stats AS (
    SELECT
        COUNT(*) AS n,
        SUM(y) AS sy,  SUM(y*y) AS syy,
        SUM(fuel) AS sf, SUM(fuel*fuel) AS sff, SUM(fuel*y) AS sfy,
        SUM(container) AS sc, SUM(container*container) AS scc, SUM(container*y) AS scy
    FROM joined
)
SELECT
    n AS months_compared,
    CAST((n*sfy - sf*sy) / (SQRT(n*sff - sf*sf) * SQRT(n*syy - sy*sy)) AS DECIMAL(6,3)) AS corr_fuel_vs_freight_cost,
    CAST((n*scy - sc*sy) / (SQRT(n*scc - sc*sc) * SQRT(n*syy - sy*sy)) AS DECIMAL(6,3)) AS corr_container_vs_freight_cost
FROM stats;

-- 9c. Freight cost per kg by transit mode and month, with indices
SELECT
    DATEFROMPARTS(YEAR(fs.ship_date), MONTH(fs.ship_date), 1) AS ship_month,
    c.transit_mode,
    CAST(SUM(fs.freight_cost_usd) / NULLIF(SUM(fs.shipment_weight_kg), 0) AS DECIMAL(10,4)) AS freight_cost_per_kg,
    MAX(mi.fuel_price_index)         AS fuel_price_index,
    MAX(mi.container_freight_index)  AS container_freight_index
FROM [fact shipment] fs
JOIN [carriers] c ON fs.carrier_id = c.carrier_id
JOIN [market indicators] mi
     ON CAST(mi.[month] AS DATE) = DATEFROMPARTS(YEAR(fs.ship_date), MONTH(fs.ship_date), 1)
GROUP BY DATEFROMPARTS(YEAR(fs.ship_date), MONTH(fs.ship_date), 1), c.transit_mode
ORDER BY ship_month, c.transit_mode;


/* ============================================================================
   Q10. WHAT IS THE FULL LANDED COST AND MARGIN PICTURE?
   ----------------------------------------------------------------------------
   Shipments are aggregated by po_number first so that joining to Purchase Order
   does not multiply rows. This assumes po_number is unique (see check 0a).
   Revenue is a proxy: units fulfilled from inventory (demanded minus unmet)
   multiplied by list_price_usd. Treat margin as an estimate, not accounting profit.
   ============================================================================ */

-- 10a. By SKU
WITH freight_po AS (
    SELECT
        po_number,
        SUM(freight_cost_usd)  AS freight_cost,
        SUM(quantity_delivered) AS qty_delivered
    FROM [fact shipment]
    GROUP BY po_number
),
po_sku AS (
    SELECT
        po.sku_id,
        SUM(po.quantity_ordered)             AS qty_ordered,
        SUM(po.total_order_value_usd)        AS purchase_cost,
        SUM(ISNULL(f.freight_cost, 0))       AS freight_cost,
        SUM(ISNULL(f.qty_delivered, 0))      AS qty_delivered
    FROM [Purchase Order] po
    LEFT JOIN freight_po f ON po.po_number = f.po_number
    GROUP BY po.sku_id
),
inv AS (
    SELECT
        sku_id,
        SUM(holding_cost_usd)                AS holding_cost,
        SUM(units_demanded - units_unmet)    AS units_fulfilled
    FROM [inventory monthly]
    GROUP BY sku_id
)
SELECT
    p.sku_id,
    p.product_category,
    CAST(ps.purchase_cost AS DECIMAL(18,2))                              AS purchase_cost_usd,
    CAST(ps.freight_cost AS DECIMAL(18,2))                               AS freight_cost_usd,
    CAST(ISNULL(i.holding_cost, 0) AS DECIMAL(18,2))                     AS holding_cost_usd,
    CAST(ps.purchase_cost + ps.freight_cost + ISNULL(i.holding_cost, 0) AS DECIMAL(18,2)) AS total_landed_cost_usd,
    CAST((ps.purchase_cost + ps.freight_cost + ISNULL(i.holding_cost, 0))
         / NULLIF(ps.qty_delivered, 0) AS DECIMAL(12,4))                 AS landed_cost_per_unit_usd,
    p.list_price_usd,
    CAST(i.units_fulfilled * p.list_price_usd AS DECIMAL(18,2))          AS est_revenue_usd,
    CAST(i.units_fulfilled * p.list_price_usd
         - (ps.purchase_cost + ps.freight_cost + ISNULL(i.holding_cost, 0)) AS DECIMAL(18,2)) AS est_margin_usd,
    CAST(100.0 * (i.units_fulfilled * p.list_price_usd
         - (ps.purchase_cost + ps.freight_cost + ISNULL(i.holding_cost, 0)))
         / NULLIF(i.units_fulfilled * p.list_price_usd, 0) AS DECIMAL(8,2)) AS est_margin_pct
FROM po_sku ps
JOIN [products] p ON ps.sku_id = p.sku_id
LEFT JOIN inv i   ON ps.sku_id = i.sku_id
ORDER BY est_margin_pct ASC;

-- 10b. By supplier (purchase cost plus freight, with service metrics)
WITH ship_po AS (
    SELECT
        po_number,
        SUM(freight_cost_usd)                AS freight_cost,
        SUM(quantity_delivered)              AS qty_delivered,
        COUNT(*)                             AS shipments,
        SUM(CAST(otif_flag AS INT))          AS otif_hits,
        SUM(CAST(Delay_Days AS FLOAT))       AS delay_days_sum
    FROM [fact shipment]
    GROUP BY po_number
)
SELECT
    s.supplier_id,
    s.supplier_name,
    s.supplier_tier,
    s.supplier_country_code,
    CAST(SUM(po.total_order_value_usd) AS DECIMAL(18,2))                 AS purchase_cost_usd,
    CAST(SUM(ISNULL(sp.freight_cost, 0)) AS DECIMAL(18,2))               AS freight_cost_usd,
    CAST(SUM(po.total_order_value_usd + ISNULL(sp.freight_cost, 0)) AS DECIMAL(18,2)) AS landed_cost_usd,
    CAST(SUM(po.total_order_value_usd) / NULLIF(SUM(po.quantity_ordered), 0) AS DECIMAL(12,4)) AS quoted_unit_cost_usd,
    CAST(SUM(po.total_order_value_usd + ISNULL(sp.freight_cost, 0))
         / NULLIF(SUM(ISNULL(sp.qty_delivered, 0)), 0) AS DECIMAL(12,4)) AS landed_cost_per_delivered_unit_usd,
    CAST(100.0 * SUM(ISNULL(sp.otif_hits, 0)) / NULLIF(SUM(ISNULL(sp.shipments, 0)), 0) AS DECIMAL(5,2)) AS otif_pct,
    CAST(SUM(ISNULL(sp.delay_days_sum, 0)) / NULLIF(SUM(ISNULL(sp.shipments, 0)), 0) AS DECIMAL(8,2)) AS avg_delay_days
FROM [Purchase Order] po
JOIN [suppliers] s    ON po.supplier_id = s.supplier_id
LEFT JOIN ship_po sp  ON po.po_number = sp.po_number
GROUP BY s.supplier_id, s.supplier_name, s.supplier_tier, s.supplier_country_code
ORDER BY landed_cost_per_delivered_unit_usd DESC;
-- Compare quoted_unit_cost_usd with landed_cost_per_delivered_unit_usd.
-- A supplier with a low quote but a large gap is the cheap-looking, expensive-in-practice case.