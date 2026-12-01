"""
Synthetic supply chain operations dataset (relational version).
All data is SIMULATED. Structure (suppliers, SKUs, carriers, lanes, warehouses,
modes, costs) is bootstrapped from the earlier flat file; dates, delays, quality,
shortfalls, cancellations, freight cost and inventory are regenerated with
probabilistic rules (no hard cutoffs), seasonality, and named disruption events.
"""
import numpy as np, pandas as pd, re, sys
SRC = sys.argv[1]; OUT = sys.argv[2]
N_PO = 80000
rng = np.random.default_rng(42)
START, END = pd.Timestamp('2023-01-01'), pd.Timestamp('2025-12-31 23:59:59')

# ---------- load template rows from the original flat file ----------
cols = ['Supplier_ID','Supplier_Name','SKU_ID','Product_Category','Warehouse_Code','Carrier_Name',
        'Transit_Mode','Origin_Node','Destination_Node','Lead_Time_Days','Unit_Cost','Total_Order_Value']
src = pd.read_csv(SRC, usecols=cols)
src = src[src.Unit_Cost > 0]
tpl = src.sample(N_PO, random_state=7).reset_index(drop=True)
tpl['qty'] = np.maximum(1, np.round(tpl.Total_Order_Value / tpl.Unit_Cost)).astype(int)

cc = lambda s: s.str.extract(r'\(([A-Z]{2})')[0]
code = lambda s: s.str.extract(r'\(([A-Z]{5})\)')[0]
tpl['o_cc'], tpl['d_cc'] = cc(tpl.Origin_Node), cc(tpl.Destination_Node)
tpl['d_code'] = code(tpl.Destination_Node)

# ---------- dimension tables ----------
# suppliers
sup_stats = tpl.groupby('Supplier_ID').agg(name=('Supplier_Name','first'),
            spend=('Total_Order_Value','sum'), country=('o_cc', lambda s: s.value_counts().index[0]),
            category=('Product_Category', lambda s: s.value_counts().index[0])).reset_index()
sup_stats['rank'] = sup_stats.spend.rank(ascending=False, pct=True)
sup_stats['supplier_tier'] = np.where(sup_stats['rank']<=.10,'Strategic',np.where(sup_stats['rank']<=.40,'Preferred','Approved'))
sup_stats['payment_terms_days'] = [rng.choice([30,45,60,90], p=p) for p in
    [[.1,.2,.4,.3] if t=='Strategic' else [.3,.3,.3,.1] if t=='Preferred' else [.5,.3,.15,.05] for t in sup_stats.supplier_tier]]
sup_stats['onboarding_date'] = (pd.Timestamp('2015-01-01') + pd.to_timedelta(rng.integers(0, 365*8, len(sup_stats)), unit='D')).date
# latent supplier factors (NOT exported): delay factor correlated with defect level
z_d = rng.normal(size=len(sup_stats)); z_o = rng.normal(size=len(sup_stats))
sup_stats['defect_base'] = np.exp(np.log(1.3) + 0.55*z_d)
sup_stats['delay_f'] = np.exp(0.35*(0.45*z_d + np.sqrt(1-0.45**2)*z_o))
sup_stats['short_f'] = np.exp(0.40*rng.normal(size=len(sup_stats)))
dim_suppliers = sup_stats.rename(columns={'Supplier_ID':'supplier_id','name':'supplier_name','country':'supplier_country_code','category':'primary_category'})[
    ['supplier_id','supplier_name','supplier_country_code','primary_category','supplier_tier','payment_terms_days','onboarding_date']]

# products
cat_w = {'Apparel':.4,'Electronics':.8,'Perishables':1.2,'Consumer Goods':.6,'Industrials':6,'Automotive Parts':4,'Healthcare':.3,'Home & Garden':3}
cat_markup = {'Apparel':2.1,'Electronics':1.5,'Perishables':1.6,'Consumer Goods':1.8,'Industrials':1.6,'Automotive Parts':1.7,'Healthcare':1.9,'Home & Garden':1.9}
cat_hold = {'Apparel':.22,'Electronics':.25,'Perishables':.28,'Consumer Goods':.2,'Industrials':.16,'Automotive Parts':.18,'Healthcare':.2,'Home & Garden':.19}
cat_defect = {'Electronics':1.3,'Perishables':1.2,'Apparel':.9,'Healthcare':.7}
prod = tpl.groupby('SKU_ID').agg(category=('Product_Category','first'), cost=('Unit_Cost','median')).reset_index()
cat_med = prod.groupby('category').cost.transform('median')
prod['unit_weight_kg'] = np.round(np.clip(prod.category.map(cat_w) * (prod.cost/cat_med)**0.5 * np.exp(0.25*rng.normal(size=len(prod))), 0.05, 60), 3)
prod['list_price_usd'] = np.round(prod.cost * prod.category.map(cat_markup) * np.exp(0.06*rng.normal(size=len(prod))), 2)
prod['holding_cost_pct_annual'] = prod.category.map(cat_hold)
prod['shelf_life_days'] = np.where(prod.category=='Perishables', rng.integers(7, 91, len(prod)), np.nan)
dim_products = prod.rename(columns={'SKU_ID':'sku_id','category':'product_category','cost':'base_unit_cost_usd'})
dim_products['base_unit_cost_usd'] = dim_products.base_unit_cost_usd.round(2)

# warehouses
wh_city = {'ANR':('Antwerp','BE'),'ATL':('Atlanta','US'),'BOM':('Mumbai','IN'),'CDG':('Paris','FR'),'CHI':('Chicago','US'),
 'CMH':('Columbus','US'),'DFW':('Dallas','US'),'DXB':('Dubai','AE'),'EWR':('Newark','US'),'FRA':('Frankfurt','DE'),
 'GRU':('Sao Paulo','BR'),'HAM':('Hamburg','DE'),'JNB':('Johannesburg','ZA'),'LAX':('Los Angeles','US'),'LON':('London','GB'),
 'MAD':('Madrid','ES'),'MEL':('Melbourne','AU'),'MEM':('Memphis','US'),'MIA':('Miami','US'),'MIL':('Milan','IT'),
 'MTY':('Monterrey','MX'),'RNO':('Reno','US'),'RTM':('Rotterdam','NL'),'SCL':('Santiago','CL'),'SEA':('Seattle','US'),
 'SHA':('Shanghai','CN'),'SIN':('Singapore','SG'),'SYD':('Sydney','AU'),'TYO':('Tokyo','JP'),'WAW':('Warsaw','PL'),
 'YVR':('Vancouver','CA'),'YYZ':('Toronto','CA')}
region_of = {}
for c in 'US CA MX'.split(): region_of[c]='North America'
for c in 'BE FR DE GB ES IT NL PL DK'.split(): region_of[c]='Europe'
for c in 'CN IN SG JP AU BD VN KR ID TH MY TW HK'.split(): region_of[c]='Asia-Pacific'
for c in ['AE']: region_of[c]='Middle East'
for c in ['ZA']: region_of[c]='Africa'
for c in 'BR CL'.split(): region_of[c]='South America'
whs = sorted(tpl.Warehouse_Code.unique())
dim_wh = pd.DataFrame({'warehouse_code': whs})
dim_wh['city'] = dim_wh.warehouse_code.str[3:6].map(lambda k: wh_city[k][0])
dim_wh['country_code'] = dim_wh.warehouse_code.str[3:6].map(lambda k: wh_city[k][1])
dim_wh['region'] = dim_wh.country_code.map(region_of)
dim_wh['facility_type'] = rng.choice(['Distribution Center','Regional Hub','Cross-dock'], len(dim_wh), p=[.55,.3,.15])
dim_wh['capacity_units'] = (rng.integers(40, 400, len(dim_wh))*1000)

# carriers
car = tpl.groupby('Carrier_Name').Transit_Mode.agg(lambda s: s.value_counts().index[0]).reset_index()
car['carrier_id'] = [f'CAR-{i+1:03d}' for i in range(len(car))]
car['service_tier'] = rng.choice(['Premium','Standard','Economy'], len(car), p=[.25,.5,.25])
car['rel_f'] = np.exp(0.25*rng.normal(size=len(car)))
car['cost_f'] = np.exp(0.18*rng.normal(size=len(car)))
dim_carriers = car.rename(columns={'Carrier_Name':'carrier_name','Transit_Mode':'transit_mode'})[['carrier_id','carrier_name','transit_mode','service_tier']]

# lanes
lanes = tpl[['Origin_Node','Destination_Node','Transit_Mode']].drop_duplicates().reset_index(drop=True)
lanes['lane_id'] = [f'LN-{i+1:04d}' for i in range(len(lanes))]
lanes['lane_f'] = np.exp(0.25*rng.normal(size=len(lanes)))
lanes['origin_country_code'] = cc(lanes.Origin_Node); lanes['destination_country_code'] = cc(lanes.Destination_Node)
dim_lanes = lanes.rename(columns={'Origin_Node':'origin_node','Destination_Node':'destination_node','Transit_Mode':'transit_mode'})[
    ['lane_id','origin_node','origin_country_code','destination_node','destination_country_code','transit_mode']]

# date dimension
d = pd.date_range(START, '2025-12-31')
dim_date = pd.DataFrame({'date': d.date, 'year': d.year, 'quarter': d.quarter, 'month': d.month,
    'month_name': d.strftime('%b'), 'week_of_year': d.isocalendar().week.values, 'day_of_week': d.strftime('%a'),
    'is_weekend': d.dayofweek>=5, 'is_peak_season': d.month.isin([10,11,12])})

# ---------- disruption events ----------
EV = [
 dict(id='EV-01',name='Red Sea / Suez diversions',type='Geopolitical / Chokepoint',s='2023-12-15',e='2024-12-31',mode=['Ocean'],
      o=['CN','IN','SG','JP','BD','VN','AE'],dd=['BE','NL','DE','GB','FR','ES','IT','PL'],add=0.30,extra=14,rate=0.90),
 dict(id='EV-02',name='Panama Canal drought restrictions',type='Weather / Chokepoint',s='2023-06-01',e='2024-03-31',mode=['Ocean'],
      o=['CN','IN','SG','JP','BD','VN'],dest_codes=['USNYC','USEWR','USORF','USSAV','USCHS','USMIA','USHOU'],add=0.12,extra=7,rate=0.15),
 dict(id='EV-03',name='US East/Gulf port labour strike (simulated)',type='Labour',s='2024-10-01',e='2024-11-15',mode=['Ocean'],
      dest_codes=['USNYC','USEWR','USORF','USSAV','USCHS','USMIA','USHOU'],add=0.35,extra=10,rate=0.10),
 dict(id='EV-04',name='Tariff front-loading congestion, US West Coast',type='Trade policy / Congestion',s='2025-04-01',e='2025-07-31',mode=['Ocean'],
      o=['CN'],dest_codes=['USLAX','USOAK','USSEA'],add=0.15,extra=6,rate=0.25),
 dict(id='EV-05',name='Lunar New Year slowdown 2023',type='Seasonal',s='2023-01-14',e='2023-02-10',mode=['Ocean','Air','Rail','LTL Trucking'],o=['CN'],add=0.10,extra=5,rate=0.05),
 dict(id='EV-06',name='Lunar New Year slowdown 2024',type='Seasonal',s='2024-02-03',e='2024-02-28',mode=['Ocean','Air','Rail','LTL Trucking'],o=['CN'],add=0.10,extra=5,rate=0.05),
 dict(id='EV-07',name='Lunar New Year slowdown 2025',type='Seasonal',s='2025-01-22',e='2025-02-17',mode=['Ocean','Air','Rail','LTL Trucking'],o=['CN'],add=0.10,extra=5,rate=0.05),
 dict(id='EV-08',name='Atlantic hurricane season 2023',type='Weather',s='2023-08-15',e='2023-10-15',mode=['Ocean','LTL Trucking','Rail'],dest_codes=['USHOU','USMIA','USSAV','USCHS','USATL'],add=0.07,extra=4,rate=0.03),
 dict(id='EV-09',name='Atlantic hurricane season 2024',type='Weather',s='2024-08-15',e='2024-10-15',mode=['Ocean','LTL Trucking','Rail'],dest_codes=['USHOU','USMIA','USSAV','USCHS','USATL'],add=0.07,extra=4,rate=0.03),
 dict(id='EV-10',name='Atlantic hurricane season 2025',type='Weather',s='2025-08-15',e='2025-10-15',mode=['Ocean','LTL Trucking','Rail'],dest_codes=['USHOU','USMIA','USSAV','USCHS','USATL'],add=0.07,extra=4,rate=0.03),
]
def sev(ev, t):
    s,e = pd.Timestamp(ev['s']), pd.Timestamp(ev['e'])
    f = ((t - s) / (e - s)).clip(0,1)
    if ev['id']=='EV-01':
        return np.where(f<0.1, 0.6+4*f, 1.0-0.6*(f-0.1)/0.9)
    return np.ones(len(t))
def ev_mask(ev, df):
    m = (df.est >= pd.Timestamp(ev['s'])) & (df.est <= pd.Timestamp(ev['e']) + pd.Timedelta(days=1)) & df['mode'].isin(ev['mode'])
    if 'o' in ev: m &= df.o_cc.isin(ev['o'])
    if 'dd' in ev: m &= df.d_cc.isin(ev['dd'])
    if 'dest_codes' in ev: m &= df.d_code.isin(ev['dest_codes'])
    return m.values

# ---------- purchase orders ----------
tpl = tpl.merge(car[['Carrier_Name','carrier_id','rel_f','cost_f']], on='Carrier_Name').merge(
      lanes[['Origin_Node','Destination_Node','Transit_Mode','lane_id','lane_f']], on=['Origin_Node','Destination_Node','Transit_Mode'], how='left').merge(
      sup_stats[['Supplier_ID','defect_base','delay_f','short_f']], on='Supplier_ID').merge(
      prod[['SKU_ID','cost','unit_weight_kg']], on='SKU_ID')
tpl = tpl.sample(frac=1, random_state=11).reset_index(drop=True)
tpl = tpl.rename(columns={'Transit_Mode':'mode','Lead_Time_Days':'lead'})
months = pd.period_range('2023-01','2025-12',freq='M')
season = np.array([.85,.8,.95,.95,1,1,1,1.05,1.15,1.3,1.4,1.1])
w = np.array([season[p.month-1]*(1+0.09*i/12) for i,p in enumerate(months)])
cn_us = ((tpl.o_cc=='CN') & (tpl.d_cc=='US')).values
w_cn = w.copy()
for i,p in enumerate(months):
    if str(p) in ('2025-01','2025-02','2025-03','2025-04'): w_cn[i]*=1.6
    if str(p) in ('2025-05','2025-06','2025-07'): w_cn[i]*=0.7
mi = np.where(cn_us, rng.choice(36, N_PO, p=w_cn/w_cn.sum()), rng.choice(36, N_PO, p=w/w.sum()))
mstart = pd.PeriodIndex([months[i] for i in mi]).to_timestamp()
dim = pd.PeriodIndex([months[i] for i in mi]).days_in_month
order_date = mstart + pd.to_timedelta(np.floor(rng.random(N_PO)*dim).astype(int), unit='D')
est = order_date + pd.to_timedelta(tpl.lead.values, unit='D') + pd.to_timedelta(rng.integers(6,21,N_PO), unit='h')
over = (est > END)
shift = ((est[over] - END).days + 1 + rng.integers(0,25,over.sum()))
order_date = pd.Series(order_date); est = pd.Series(est)
order_date[over] = order_date[over] - pd.to_timedelta(shift, unit='D')
est[over] = est[over] - pd.to_timedelta(shift, unit='D')
order_date = order_date.clip(lower=START); tpl['est'] = est.values; tpl['order_date'] = order_date.values
tpl['est'] = pd.to_datetime(tpl.est); tpl['order_date'] = pd.to_datetime(tpl.order_date)
tpl = tpl.sort_values('order_date').reset_index(drop=True)
tpl['po_number'] = [f"PO-{d:%Y%m}-{i+1:07d}" for i,d in enumerate(tpl.order_date)]
# cost drift (mild inflation) + noise
yrs = (tpl.order_date - START).dt.days/365.0
tpl['po_unit_cost'] = np.round(tpl['cost'] * (1+0.035*yrs) * np.exp(0.05*rng.normal(size=N_PO)), 2)
tpl['po_value'] = np.round(tpl.po_unit_cost * tpl.qty, 2)

# ---------- shipments ----------
n = N_PO
base_late = tpl['mode'].map({'Air':.06,'LTL Trucking':.10,'Rail':.11,'Ocean':.15}).values
mo = tpl.est.dt.month.values
seas = np.where(np.isin(mo,[10,11,12]),1.25,np.where(np.isin(mo,[7,8,9]),1.05,0.95))
p = base_late * tpl.delay_f.values * tpl.rel_f.values * seas
add = np.zeros(n); extra_max = np.zeros(n); ev_id = np.array([None]*n, dtype=object); rate_up = np.zeros(n)
for ev in EV:
    m = ev_mask(ev, tpl); s = sev(ev, tpl.est)
    a = np.where(m, ev['add']*s, 0.0)
    better = a > add
    add = np.where(better, a, add); extra_max = np.where(better, ev['extra']*np.where(m,s,0), extra_max)
    ev_id = np.where(better & m, ev['id'], ev_id)
p = np.clip(p + add, 0.01, 0.90)
late = rng.random(n) < p
mode = tpl['mode'].values
mu = np.select([mode=='Air',mode=='LTL Trucking',mode=='Rail'],[0.2,0.4,0.9],1.3)
floor_ = np.select([mode=='Air',mode=='LTL Trucking',mode=='Rail'],[0.25,0.5,1.0],1.0)
delay_days = floor_ + rng.lognormal(mu, 0.8, n) + np.where(add>0, rng.random(n)*extra_max, 0)
delay_days = np.minimum(delay_days, 45)
early_mean = np.select([mode=='Air',mode=='LTL Trucking',mode=='Rail'],[0.15,0.35,0.6],1.0)
early_days = np.minimum(rng.exponential(early_mean), np.select([mode=='Air',mode=='LTL Trucking'],[2,3],5))
delay = np.where(late, delay_days, -early_days)
p_cancel = np.clip(0.018*tpl.delay_f.values*np.where(add>0,1.4,1.0), 0, 0.15)
cancelled = rng.random(n) < p_cancel
catf = tpl.Product_Category.map({'Perishables':1.3,'Electronics':1.1}).fillna(1.0).values
short = (rng.random(n) < np.clip(0.035*tpl.short_f.values*catf, 0, 0.3)) & ~cancelled
qty = tpl.qty.values
delivered = np.where(cancelled, 0, np.where(short, np.maximum(1, np.round(qty*rng.uniform(0.55,0.97,n))), qty)).astype(int)
defect = np.clip(tpl.defect_base.values * tpl.Product_Category.map(cat_defect).fillna(1.0).values * np.exp(0.35*rng.normal(size=n)), 0, 25).round(2)
rejected = np.round(delivered * defect/100 * rng.uniform(0.6,1.4,n)).astype(int)
status = np.where(cancelled,'Cancelled',np.where(late&short,'Delayed & Shorted',np.where(late,'Delayed',np.where(short,'Shorted','OTIF'))))
actual = tpl.est.values + (delay*86400*1e9).astype('timedelta64[ns]')
actual = pd.Series(pd.to_datetime(actual)); actual[cancelled] = pd.NaT
proc = np.minimum(rng.integers(1,5,n), np.maximum(tpl.lead.values-1,0))
ship_date = (tpl.order_date + pd.to_timedelta(proc, unit='D'))
transit = (actual - ship_date).dt.total_seconds()/86400
# market indicators (monthly) and freight cost
mm = pd.period_range('2023-01','2025-12',freq='M').to_timestamp()
fuel = 100*np.exp(np.cumsum(rng.normal(0,0.025,36)) - 0.02*np.sin(np.arange(36)/5))
cont = np.full(36,100.0)
for ev in EV:
    s,e = pd.Timestamp(ev['s']), pd.Timestamp(ev['e'])
    mend = mm + pd.offsets.MonthEnd(0)
    lo = np.maximum(mm.values, np.datetime64(s)); hi = np.minimum(mend.values, np.datetime64(e))
    ov = np.clip(((hi - lo) / np.timedelta64(1,'D')) + 1, 0, None) / 30.0
    ov = np.clip(ov,0,1); sv = sev(ev, pd.Series(mm)) if ev['id']=='EV-01' else 1
    cont = cont + 100*ev['rate']*ov*(sv if ev['id']=='EV-01' else 1) * (1 if 'Ocean' in ev['mode'] else 0.3)
cont = cont*np.exp(rng.normal(0,0.03,36))
mkt = pd.DataFrame({'month': mm.date, 'fuel_price_index': fuel.round(1), 'container_freight_index': cont.round(1)})
mk = pd.DataFrame({'fuel': fuel, 'cont': cont}, index=mm)
est_m = tpl.est.dt.to_period('M').dt.to_timestamp()
fuel_m = mk.fuel.reindex(est_m).values; cont_m = mk.cont.reindex(est_m).values
rate_kg = np.select([mode=='Air',mode=='Ocean',mode=='Rail'],[4.2,0.16,0.38],0.75)
fw = np.select([mode=='Air',mode=='Ocean',mode=='Rail'],[0.8,0.5,0.4],0.9)
fuel_mult = 1 + fw*(fuel_m/100 - 1)
cont_mult = np.where(mode=='Ocean', cont_m/100, 1.0)
weight = np.round(qty * tpl.unit_weight_kg.values, 1)
min_chg = np.where(mode=='Air',150,80)
freight = np.maximum(min_chg, weight*rate_kg*tpl.lane_f.values*tpl.cost_f.values*fuel_mult*cont_mult*np.exp(0.12*rng.normal(size=n)))
cap = 0.30*tpl.po_value.values
freight = np.clip(freight, np.minimum(min_chg, cap), cap)
freight = np.where(cancelled, 0, freight).round(2)

ship = pd.DataFrame({
  'shipment_id': [f'SHP{i+1:08d}' for i in range(n)], 'po_number': tpl.po_number, 'carrier_id': tpl.carrier_id, 'lane_id': tpl.lane_id,
  'ship_date': ship_date.dt.date, 'estimated_delivery_ts': tpl.est.dt.strftime('%Y-%m-%d %H:%M:%S'),
  'actual_delivery_ts': actual.dt.strftime('%Y-%m-%d %H:%M:%S'),
  'delay_days': np.where(cancelled, np.nan, np.round(delay,2)),
  'actual_transit_days': np.where(cancelled, np.nan, transit.round(2)),
  'quantity_delivered': delivered, 'quantity_rejected': np.where(cancelled, 0, rejected),
  'defect_rate_pct': np.where(cancelled, np.nan, defect),
  'delivery_status': status,
  'on_time_flag': np.where(cancelled, np.nan, (delay<=0).astype(float)),
  'in_full_flag': np.where(cancelled, np.nan, (~short).astype(float)),
  'otif_flag': np.where(cancelled, 0, ((delay<=0)&(~short)).astype(int)),
  'shipment_weight_kg': weight, 'freight_cost_usd': freight, 'disruption_event_id': np.where(add>0, ev_id, None)})
# realistic missingness: ~3% of defect measurements not recorded
miss = (rng.random(n) < 0.03) & ~cancelled
ship.loc[miss, ['defect_rate_pct','quantity_rejected']] = np.nan
# ---------- purchase order table ----------
po = pd.DataFrame({'po_number': tpl.po_number, 'order_date': tpl.order_date.dt.date, 'supplier_id': tpl.Supplier_ID,
   'sku_id': tpl.SKU_ID, 'warehouse_code': tpl.Warehouse_Code, 'quantity_ordered': tpl.qty, 'unit_cost_usd': tpl.po_unit_cost,
   'total_order_value_usd': tpl.po_value, 'promised_lead_time_days': tpl.lead, 'promised_delivery_ts': tpl.est.dt.strftime('%Y-%m-%d %H:%M:%S')})

# ---------- inventory monthly snapshots ----------
pairs = tpl.groupby(['SKU_ID','Warehouse_Code']).size().sort_values(ascending=False).head(2500).reset_index()[['SKU_ID','Warehouse_Code']]
acc = (delivered - np.where(cancelled,0,rejected)).clip(0)
rc = pd.DataFrame({'SKU_ID':tpl.SKU_ID,'Warehouse_Code':tpl.Warehouse_Code,
     'm': pd.Series(actual).dt.to_period('M').dt.to_timestamp(), 'acc': acc}).dropna(subset=['m'])
rc = rc.merge(pairs, on=['SKU_ID','Warehouse_Code'])
rc = rc.groupby(['SKU_ID','Warehouse_Code','m']).acc.sum().unstack('m').reindex(columns=mm, fill_value=0).fillna(0)
rc = pairs.merge(rc.reset_index(), on=['SKU_ID','Warehouse_Code'], how='left').fillna(0)
R = rc[list(mm)].values; avg = R.mean(axis=1)
dseas = np.array([season[m.month-1] for m in mm])
roll = pd.DataFrame(R.T).rolling(9, center=True, min_periods=1).mean().values.T
D = np.round(roll*0.92*dseas[None,:]/season.mean()*np.exp(0.30*rng.normal(size=R.shape)))
stock = np.zeros_like(R); unmet = np.zeros_like(R); prev = np.round(roll[:,0]*3.0)
for t in range(36):
    avail = prev + R[:,t]; sold = np.minimum(avail, D[:,t]); unmet[:,t] = D[:,t]-sold
    prev = avail - sold; stock[:,t] = prev
safety = np.round(0.6*D.mean(axis=1))
cost_map = prod.set_index('SKU_ID').cost; hold_map = prod.set_index('SKU_ID').holding_cost_pct_annual
cst = rc.SKU_ID.map(cost_map).values; hp = rc.SKU_ID.map(hold_map).values
inv = pd.DataFrame({'sku_id': np.repeat(rc.SKU_ID.values,36), 'warehouse_code': np.repeat(rc.Warehouse_Code.values,36),
   'snapshot_month': np.tile(mm.date,len(rc)), 'units_received': R.ravel().astype(int), 'units_demanded': D.ravel().astype(int),
   'units_unmet': unmet.ravel().astype(int), 'stock_on_hand': stock.ravel().astype(int), 'safety_stock': np.repeat(safety,36).astype(int)})
inv['stockout_flag'] = (inv.units_unmet>0).astype(int)
inv['below_safety_stock_flag'] = (inv.stock_on_hand < inv.safety_stock).astype(int)
inv['days_of_cover'] = np.where(inv.units_demanded>0, (inv.stock_on_hand/(inv.units_demanded/30)).round(1), np.nan)
inv['holding_cost_usd'] = (inv.stock_on_hand*np.repeat(cst,36)*np.repeat(hp,36)/12).round(2)

# ---------- events table ----------
ev_tbl = pd.DataFrame([{'event_id':e['id'],'event_name':e['name'],'event_type':e['type'],'start_date':e['s'],'end_date':e['e'],
   'affected_modes':', '.join(e['mode']),'affected_origins':', '.join(e.get('o',[])) or 'Any','affected_destinations':', '.join(e.get('dd',[])+e.get('dest_codes',[])) or 'Any',
   'delay_probability_uplift':e['add'],'max_extra_delay_days':e['extra'],'freight_rate_uplift':e['rate'],
   'note':'Event window approximates a real-world episode; impact size is simulated'} for e in EV])

# ---------- write ----------
keep_sup = set(tpl.Supplier_ID); keep_sku=set(tpl.SKU_ID)
tables = {'dim_suppliers':dim_suppliers[dim_suppliers.supplier_id.isin(keep_sup)], 'dim_products':dim_products[dim_products.sku_id.isin(keep_sku)],
 'dim_warehouses':dim_wh, 'dim_carriers':dim_carriers, 'dim_lanes':dim_lanes[dim_lanes.lane_id.isin(set(tpl.lane_id))], 'dim_date':dim_date,
 'fact_purchase_orders':po, 'fact_shipments':ship, 'fact_inventory_monthly':inv,
 'ref_disruption_events':ev_tbl, 'ref_market_indicators':mkt}
for k,v in tables.items(): v.to_csv(f'{OUT}/{k}.csv', index=False)
print({k:len(v) for k,v in tables.items()})
