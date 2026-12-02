# Supply Chain Operations: Relational Dataset (2023-2025)


**ALL DATA IN THIS PACKAGE IS SIMULATED.** It is not from a real company. The structure (suppliers, SKUs,
carriers, ports/lanes, warehouses, modes, lead times, unit costs) is bootstrapped from an earlier flat synthetic
file. Dates, delays, defects, shortfalls, cancellations, freight cost and inventory were regenerated with
probabilistic rules, seasonality and named disruption events. Disruption windows approximate real episodes,
but their impact sizes are simulated. Do not present findings as real-world business conclusions.
Reproduce with `python generate_data.py <original_flat_csv> <output_folder>` (seed 42).

<img width="868" height="496" alt="image" src="Carriers.png" />

## Tables (11)
| Table | Rows | Grain / key |
|---|---|---|
| dim_suppliers | 1,486 | supplier_id |
| dim_products | 19,000 | sku_id |
| dim_warehouses | 37 | warehouse_code |
| dim_carriers | 48 | carrier_id |
| dim_lanes | 3,165 | lane_id (origin + destination + mode) |
| dim_date | 1,096 | date |
| fact_purchase_orders | 80,000 | po_number |
| fact_shipments | 80,000 | shipment_id (1 per PO) |
| fact_inventory_monthly | 90,000 | sku_id + warehouse_code + snapshot_month (2,500 pairs x 36 months) |
| ref_disruption_events | 10 | event_id |
| ref_market_indicators | 36 | month |

## Relationships
- fact_shipments.po_number -> fact_purchase_orders.po_number
- fact_shipments.carrier_id -> dim_carriers.carrier_id; fact_shipments.lane_id -> dim_lanes.lane_id
- fact_shipments.disruption_event_id -> ref_disruption_events.event_id (nullable)
- fact_purchase_orders.supplier_id -> dim_suppliers; .sku_id -> dim_products; .warehouse_code -> dim_warehouses
- fact_inventory_monthly.sku_id / warehouse_code -> dim_products / dim_warehouses
- Dates join to dim_date.date; month fields join to ref_market_indicators.month
- fact_inventory_monthly.units_received is built from accepted units in fact_shipments, so inventory ties back to delivery performance.

## Key columns
**fact_shipments**: ship_date; estimated_delivery_ts; actual_delivery_ts (blank if cancelled); delay_days (positive = late);
actual_transit_days; quantity_delivered; quantity_rejected; defect_rate_pct; delivery_status (OTIF / Delayed / Shorted /
Delayed & Shorted / Cancelled); on_time_flag; in_full_flag; otif_flag (1 only if on time AND in full);
shipment_weight_kg; freight_cost_usd; disruption_event_id (shipment fell inside an event window; not proof of cause).

**fact_purchase_orders**: order_date; quantity_ordered; unit_cost_usd; total_order_value_usd; promised_lead_time_days; promised_delivery_ts.

**fact_inventory_monthly**: units_received; units_demanded; units_unmet; stock_on_hand; safety_stock; stockout_flag;
below_safety_stock_flag; days_of_cover; holding_cost_usd.

**ref_disruption_events**: window, affected modes/origins/destinations, delay_probability_uplift, max_extra_delay_days, freight_rate_uplift.
**ref_market_indicators**: monthly fuel_price_index and container_freight_index (simulated, base ~100).

## Deliberate data-quality features (for cleaning practice)
- Cancelled orders (2.0%) have no actual delivery date, delay, transit time or defect rate.
- ~3% of non-cancelled shipments are missing defect_rate_pct and quantity_rejected.
- Orders are placed 2023-01-01 to 2025-12-31 and deliveries are capped at 2025-12-31.

## Sanity checks run on this build
- All primary keys unique; all foreign keys resolve.
- Delivery status: OTIF 81.0%, Delayed 13.1%, Shorted 3.4%, Delayed & Shorted 0.5%, Cancelled 2.0%.
- OTIF by mode: Air 87.5%, LTL 83.3%, Rail 84.4%, Ocean 74.9%. By year: 2023 82.1%, 2024 79.3%, 2025 81.6%.
- OTIF is 82.9% outside event windows, 56.7% during the Red Sea/Suez event and 42.2% during the simulated US port strike.
- Supplier OTIF varies widely (about 40% to 100% for suppliers with 30+ shipments) and has a weak negative link to defect rate (correlation about -0.2). There is no hard cutoff.
- Freight as % of order value (median): Air ~8.7%, LTL ~1.9%, Rail ~1.0%, Ocean ~0.4%.
- Stockout rate in inventory snapshots ~11.6% of SKU-warehouse-months.

## Known limitations
- Synthetic: relationships come from generator rules, so recovered patterns reflect those rules.
- No lane distances or coordinates; transit time comes from mode and lane.
- Inventory covers the 2,500 busiest SKU-warehouse pairs, not every SKU. Stockouts decline over 2023-2025 partly because of how the simulation starts.
- Lead times and routes are inherited from the earlier flat file.
