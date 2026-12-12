export type OrderType = 'dine_in' | 'takeaway' | 'delivery';

export type OrderStatus =
  | 'pending'
  | 'confirmed'
  | 'preparing'
  | 'ready'
  | 'out_for_delivery'
  | 'completed'
  | 'cancelled';

export type TableStatus = 'available' | 'occupied' | 'reserved' | 'cleaning';

/** Driver-facing sub-status (Driver Dashboard). Independent of OrderStatus —
 *  meaningful only when order_type === 'delivery'. See
 *  docs/sql-archive/schema_driver_dashboard.sql. */
export type DeliveryStatus = 'unassigned' | 'accepted' | 'picked_up' | 'on_the_way' | 'delivered';

export interface Category {
  id: number;
  name: string;
  icon: string;
  /** Optional photo for the square category icon on the e-menu — falls
   *  back to `icon` (emoji) when not set. */
  image_url: string | null;
  sort_order: number;
  is_active: boolean;
}

/** A banner in the promo/discount carousel shown under the top bar, above
 *  the category rail. Image-only — any offer text is part of the uploaded
 *  picture itself, there's no separate title/subtitle rendered on top. */
export interface Promotion {
  id: number;
  image_url: string;
  sort_order: number;
  is_active: boolean;
  /** Product/pack opened when the customer taps this banner (migration_v22). */
  link_product_id?: number | null;
}

export interface ProductImage {
  id: number;
  product_id: number;
  url: string;
  sort_order: number;
}

export interface Product {
  id: number;
  category_id: number | null;
  name: string;
  description: string;
  price: number;
  image_url: string;
  is_available: boolean;
  stock: number;
  /** Extra gallery photos in addition to image_url (the cover photo). */
  images?: ProductImage[];
  /** Sauces the admin picked for this specific product (New/Edit product
   *  modal) — same per-product model as Supplements. May include hidden
   *  (is_active === false) ones; the customer sheet filters those out
   *  itself. */
  sauces?: Sauce[];
  /** Supplements the admin picked for this specific product (New/Edit
   *  product modal) — same per-product model as Sauces. May include
   *  hidden (is_active === false) ones; the customer sheet filters those
   *  out itself. */
  supplements?: Supplement[];
  /** Size/format choices for this product (e.g. a drink's Can 33cl vs
   *  Bottle 1L). May include hidden (is_available === false) ones; the
   *  customer sheet filters those out itself. Empty/undefined for a
   *  product that only comes in one size — the plain `price` applies. */
  variants?: ProductVariant[];
  /** Server-computed on GET /api/products: false when the product (or all
   *  of its sizes) is out of stock. The public API hides `stock` itself, so
   *  this is what the customer menu uses to grey out sold-out items. */
  in_stock?: boolean;
  /** Optional card badge on the customer menu (migration_v21). Null/absent =
   *  no badge. */
  badge?: ProductBadge | null;
  /** A pack: one product, one price, made of several other products
   *  (migration_v22). Packs are sold as-is — no sizes, no add-ons. */
  is_pack?: boolean;
  /** What a pack contains (server-built, packs only). */
  pack_items?: PackItem[];
  /** What the contents would cost bought separately — the "value" the
   *  customer saves against. Server-computed, packs only. */
  pack_value?: number;
}

export type ProductBadge = 'popular' | 'new' | 'limited';

/** One line of a pack's contents, as sent by GET /api/products. */
export interface PackItem {
  product_id: number;
  /** The size of the product this line uses, when it has sizes. */
  variant_id?: number | null;
  /** Display name — includes the size, e.g. "Coca Cola (33cl)". */
  name: string;
  quantity: number;
}

/** A size/format row under one product (e.g. a drink's "Can 33cl" vs
 *  "Bottle 1L"). Unlike Sauce/Supplement, a variant belongs to exactly one
 *  product and its price REPLACES the product's base price when chosen —
 *  it isn't an add-on. Optional: most products have none. */
export interface ProductVariant {
  id: number;
  product_id: number;
  name: string;
  price: number;
  is_available: boolean;
  sort_order: number;
  /** Optional photo (ideally a transparent PNG, like sauces/supplements).
   *  Falls back to a generic icon in the UI when empty. */
  image_url?: string | null;
  /** Stock of THIS size. Only sent to staff — the public API strips it,
   *  exactly like products.stock. */
  stock?: number;
  /** Server-computed "can this size still be ordered?" — sent to the public
   *  menu instead of the stock number. Undefined only on staff payloads
   *  that carry `stock` instead. */
  in_stock?: boolean;
}

export interface Sauce {
  id: number;
  name: string;
  price: number;
  is_active: boolean;
  sort_order: number;
  image_url: string | null;
}

/** Same shape as Sauce — paid add-ons like double cheese, extra meat, kofta,
 *  double chicken. Which products offer which supplement (and, since
 *  migration v6, which sauce) is chosen per-product by the admin. */
export interface Supplement {
  id: number;
  name: string;
  price: number;
  is_active: boolean;
  sort_order: number;
  image_url: string | null;
}

/** Snapshot of a sauce as recorded on an order_item — never a live FK join. */
export interface OrderItemSauce {
  name: string;
  price: number;
}

/** Snapshot of a supplement as recorded on an order_item — never a live FK join. */
export interface OrderItemSupplement {
  name: string;
  price: number;
}

export interface RestaurantTable {
  id: number;
  table_number: number;
  seats: number;
  status: TableStatus;
}

export interface OrderItem {
  id: number;
  order_id: number;
  product_id: number | null;
  product_name: string;
  unit_price: number;
  quantity: number;
  line_total: number;
  sauces?: OrderItemSauce[];
  supplements?: OrderItemSupplement[];
  /** Snapshot of the chosen size/format at order time, e.g. "Bottle 1L".
   *  variant_id is kept for reporting but, like product_id, must never be
   *  used for display — a later rename must not rewrite history. */
  variant_id?: number | null;
  variant_name?: string | null;
  /** For a pack line: what was inside, e.g. "1× Burger, 1× Frites, 1× Coca"
   *  — copied at order time so the kitchen and the invoice always show it. */
  pack_contents?: string | null;
}

export interface Order {
  id: number;
  order_type: OrderType;
  status: OrderStatus;
  table_number: number | null;
  customer_name: string | null;
  customer_phone: string | null;
  delivery_address: string | null;
  /** Coordinates picked by the customer on the checkout map (or
   *  reverse-geocoded from that pick). Null when they only typed a text
   *  address — every UI that uses these must fall back to the address
   *  string alone. */
  delivery_lat?: number | null;
  delivery_lng?: number | null;
  notes: string | null;
  subtotal: number;
  /** Snapshot of settings.delivery_fee at order time (0 unless order_type
   *  is 'delivery'), so historical totals stay correct even if the fee
   *  changes later in Settings. */
  delivery_fee: number;
  total: number;
  payment_method: string;
  created_at: string;
  updated_at: string;
  items?: OrderItem[];
  /** Driver Dashboard fields — present once schema_driver_dashboard.sql has
   *  been applied; undefined on installs that haven't migrated yet. */
  driver_id?: string | null;
  delivery_status?: DeliveryStatus;
  delivered_at?: string | null;
  /** Set whenever an order is cancelled (customer self-cancel, driver
   *  mid-route abandon, or admin/kitchen). Null for every non-cancelled
   *  order. See `cancelled_by` for who cancelled it. */
  cancel_reason?: string | null;
  /** Who cancelled the order — 'customer' (self-service tracker,
   *  within the 5-minute PENDING window), 'driver', or 'staff'.
   *  Null/undefined for orders that were never cancelled. */
  cancelled_by?: 'customer' | 'driver' | 'staff' | null;
  /** Per-order secret returned once at creation (POST /api/orders).
   *  Stored in localStorage, sent back as ?order_token= so the customer can
   *  track their own order without any login. Never rendered. */
  order_token?: string;
  /** 4-digit delivery proof shown to the customer in their tracker. The
   *  driver must ask for it at the door; the API requires it to close a
   *  delivery. Stripped from every driver-app response (the driver must
   *  never read it from the API), visible to staff for phone support. */
  delivery_otp?: string | null;
}

export interface InventoryLog {
  id: number;
  product_id: number;
  /** Set when the movement concerns one size of the product. */
  variant_id?: number | null;
  change: number;
  reason: 'initial' | 'restock' | 'sale' | 'waste' | 'correction';
  notes: string | null;
  created_at: string;
}

export interface Stats {
  revenue_today: number;
  orders_today: number;
  completed_today: number;
  active_orders: number;
  avg_order: number;
  by_type: Record<OrderType, number>;
}

export interface Settings {
  id: number;
  restaurant_name: string;
  /** The single pre-split logo. Kept as the fallback for restaurants that
   *  haven't uploaded the light/dark pair yet — never read directly by the
   *  UI, always through resolveLogoSrc()/<AppLogo /> (see lib/logo.ts). */
  logo_url: string;
  /** Black wordmark, for light backgrounds. Null/absent on a deployment
   *  where migration_v17 hasn't run yet, hence the nullable type. */
  light_logo_url: string | null;
  /** White wordmark, for dark backgrounds (dark mode, admin sidebar,
   *  driver top bar). */
  dark_logo_url: string | null;
  /** Optional photo for the "All" tile in the e-menu category rail — falls
   *  back to the ✨ emoji when not set. Lives here (not on a category row)
   *  because "All" isn't a real category. */
  all_category_image_url: string | null;
  address: string;
  phone: string;
  contact_email: string;
  opening_hours: string;
  delivery_fee: number;
  delivery_min_order: number;
  /** Delivery is free once the subtotal reaches this amount. 0/absent = off
   *  (absent on installs that haven't run migration_v21). */
  free_delivery_threshold?: number;
  new_order_sound_enabled: boolean;
  low_stock_threshold: number;
  brand_color: string;
  /** Optional second brand colour (migration_v24); null/absent = none. */
  brand_color_2?: string | null;
  /** Theme offered to NEW visitors (migration_v24); absent = 'system'. */
  default_theme?: 'system' | 'dark' | 'light';
  updated_at: string;
}

export const ACTIVE_STATUSES: OrderStatus[] = [
  'pending',
  'confirmed',
  'preparing',
  'ready',
  'out_for_delivery',
];