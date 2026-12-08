import { useEffect, useRef, useState } from 'react';
import { Droplet, ImagePlus, Layers, Link2, Package, Pencil, Plus, Trash2, X } from 'lucide-react';
import type { Category, Product, ProductImage, ProductVariant, Promotion, Sauce, Settings, Supplement } from '../../lib/types';
import { api } from '../../lib/api';
import supabase from '../../lib/supabase';
import { optimizeImage } from '../../lib/imageCompress';
import { money } from '../../lib/format';
import { setCachedSettings, useSettings } from '../../lib/settings';
import { useLang } from '../../lib/i18n';
import Modal from '../../components/ui/Modal';
import Spinner from '../../components/ui/Spinner';

const EMPTY_FORM = {
  name: '',
  description: '',
  price: '',
  category_id: '',
  image_url: '',
  stock: '20',
  is_available: true,
  badge: '',
  is_pack: false,
};

/** One line of a pack being edited. */
interface PackLine { product_id: number; variant_id: number | null; quantity: number }
const lineKey = (l: { product_id: number; variant_id: number | null }) => `${l.product_id}:${l.variant_id ?? 0}`;

/** What a product costs when bought on its own — a product with sizes counts
 *  at its cheapest available size (same rule as the server's pack value). */
const unitPriceOf = (p: Product): number => {
  const vs = (p.variants ?? []).filter((v) => v.is_available).map((v) => v.price);
  return vs.length ? Math.min(...vs) : p.price;
};

export default function MenuManagePage() {
  const { t } = useLang();
  const [categories, setCategories] = useState<Category[]>([]);
  const [products, setProducts] = useState<Product[]>([]);
  const [packLines, setPackLines] = useState<PackLine[]>([]);
  // Stock typed in a size's field but not yet committed, and the saves still
  // in flight — so "Enregistrer" can wait for them (see commitVariantStock).
  const [stockDraft, setStockDraft] = useState<Record<number, string>>({});
  const stockSaves = useRef<Set<Promise<void>>>(new Set());
  const [copiedPackId, setCopiedPackId] = useState<number | null>(null);
  const [sauces, setSauces] = useState<Sauce[]>([]);
  const [supplements, setSupplements] = useState<Supplement[]>([]);
  const [promotions, setPromotions] = useState<Promotion[]>([]);
  const [loading, setLoading] = useState(true);

  const [newCat, setNewCat] = useState({ name: '', icon: '🍽️', image_url: '' });
  const [uploadingCategoryPhoto, setUploadingCategoryPhoto] = useState<'new' | number | null>(null);
  const [uploadingPromotion, setUploadingPromotion] = useState(false);
  const [uploadingAllIcon, setUploadingAllIcon] = useState(false);
  const settings = useSettings();
  const [newSauce, setNewSauce] = useState({ name: '', price: '', image_url: '' });
  const [savingSauce, setSavingSauce] = useState(false);
  const [uploadingSaucePhoto, setUploadingSaucePhoto] = useState<'new' | number | null>(null);
  const [newSupplement, setNewSupplement] = useState({ name: '', price: '', image_url: '' });
  const [savingSupplement, setSavingSupplement] = useState(false);
  const [uploadingSupplementPhoto, setUploadingSupplementPhoto] = useState<'new' | number | null>(null);
  const [modalOpen, setModalOpen] = useState(false);
  const [editing, setEditing] = useState<Product | null>(null);
  const [form, setForm] = useState(EMPTY_FORM);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState('');
  const [uploading, setUploading] = useState(false);

  // Gallery photos (in addition to the single cover `image_url`). Saved
  // products keep theirs in `gallery`; a brand-new product has nowhere to
  // attach photos to yet, so uploads sit in `pendingGallery` (URLs already
  // in storage) until `save()` creates the product and links them.
  const [gallery, setGallery] = useState<ProductImage[]>([]);
  const [pendingGallery, setPendingGallery] = useState<string[]>([]);
  const [galleryUploading, setGalleryUploading] = useState(false);

  // Which sauces and supplements (from the general catalogs above) this
  // specific product offers — set from `product.sauces` / `.supplements`
  // when editing, sent back as `sauce_ids` / `supplement_ids` on save.
  // Both are per-product picks that live on the product form itself.
  const [selectedSauceIds, setSelectedSauceIds] = useState<number[]>([]);
  const [selectedSupplementIds, setSelectedSupplementIds] = useState<number[]>([]);

  // Sizes/formats (e.g. a drink's Can 33cl vs Bottle 1L) — owned directly by
  // the product, same "saved rows + pending queue for a not-yet-created
  // product" split as the gallery above (not a shared catalog like sauces).
  const [variants, setVariants] = useState<ProductVariant[]>([]);
  const [pendingVariants, setPendingVariants] = useState<{ name: string; price: string; stock: string; image_url: string }[]>([]);
  const [newVariant, setNewVariant] = useState({ name: '', price: '', stock: '', image_url: '' });
  const [savingVariant, setSavingVariant] = useState(false);
  const [uploadingVariantPhoto, setUploadingVariantPhoto] = useState<'new' | number | null>(null);

  const load = () => {
    // Staff screen: use api() (Bearer) so hidden rows AND real stock levels
    // come back. Raw fetch without token hides stock from the admin.
    Promise.all([
      api<Category[]>('/api/categories').catch(() => []),
      api<Product[]>('/api/products').catch(() => []),
      api<Sauce[]>('/api/sauces').catch(() => []),
      api<Supplement[]>('/api/sauces?type=supplement').catch(() => []),
      api<Promotion[]>('/api/categories?type=promotion').catch(() => []),
    ])
      .then(([c, p, s, sup, promos]) => {
        setCategories(Array.isArray(c) ? c : []);
        setProducts(Array.isArray(p) ? p : []);
        setSauces(Array.isArray(s) ? s : []);
        setSupplements(Array.isArray(sup) ? sup : []);
        setPromotions(Array.isArray(promos) ? promos : []);
      })
      .catch(console.error)
      .finally(() => setLoading(false));
  };

  useEffect(load, []);

  const catName = (id: number | null) => categories.find((c) => c.id === id)?.name ?? '—';

  const openAdd = () => {
    setEditing(null);
    setForm(EMPTY_FORM);
    setPackLines([]);
    setStockDraft({});
    setError('');
    setGallery([]);
    setPendingGallery([]);
    setSelectedSauceIds([]);
    setSelectedSupplementIds([]);
    setVariants([]);
    setPendingVariants([]);
    setNewVariant({ name: '', price: '', stock: '', image_url: '' });
    setModalOpen(true);
  };

  const openEdit = (p: Product) => {
    setEditing(p);
    setForm({
      name: p.name,
      description: p.description,
      price: String(p.price),
      category_id: p.category_id ? String(p.category_id) : '',
      image_url: p.image_url,
      stock: String(p.stock),
      is_available: p.is_available,
      badge: p.badge ?? '',
      is_pack: p.is_pack === true,
    });
    setPackLines((p.pack_items ?? []).map((i) => ({ product_id: i.product_id, variant_id: i.variant_id ?? null, quantity: i.quantity })));
    setStockDraft({});
    setError('');
    setGallery(p.images ?? []);
    setPendingGallery([]);
    setSelectedSauceIds((p.sauces ?? []).map((s) => s.id));
    setSelectedSupplementIds((p.supplements ?? []).map((s) => s.id));
    setVariants(p.variants ?? []);
    setPendingVariants([]);
    setNewVariant({ name: '', price: '', stock: '', image_url: '' });
    setModalOpen(true);
  };

  const save = async () => {
    if (!form.name.trim() || !form.price || isNaN(Number(form.price))) {
      setError(t('menu.error_name_price'));
      return;
    }
    if (form.is_pack && packLines.length === 0) {
      setError(t('menu.pack.no_items'));
      return;
    }
    setSaving(true);
    setError('');
    // Anything typed in a size's stock field, and any size-stock save already
    // under way, must land BEFORE the form closes and the list reloads.
    variants.forEach(commitVariantStock);
    await Promise.allSettled([...stockSaves.current]);
    const payload = {
      name: form.name.trim(),
      description: form.description,
      price: Number(form.price),
      category_id: form.category_id ? Number(form.category_id) : null,
      image_url: form.image_url,
      // With sizes, stock lives on each size and products.stock is their sum
      // (kept by the database) — sending a stale number here would overwrite it.
      ...(variants.length + pendingVariants.length > 0 ? {} : { stock: Number(form.stock) || 0 }),
      is_available: form.is_available,
      // Sent only when it changed / is set, so a database without
      // migration_v21 can still save products.
      ...((editing ? (editing.badge ?? '') !== form.badge : form.badge !== '') ? { badge: form.badge || null } : {}),
      // Pack fields are only sent when relevant, so a database without
      // migration_v22 can still save ordinary products.
      ...((editing ? (editing.is_pack === true) !== form.is_pack : form.is_pack) ? { is_pack: form.is_pack } : {}),
      ...(form.is_pack ? { pack_items: packLines } : {}),
      sauce_ids: selectedSauceIds,
      supplement_ids: selectedSupplementIds,
    };
    try {
      if (editing) {
        await api('/api/products', { method: 'PUT', body: JSON.stringify({ id: editing.id, ...payload }) });
      } else {
        const created = await api<Product>('/api/products', { method: 'POST', body: JSON.stringify(payload) });
        // Flush any gallery photos uploaded before the product existed.
        if (pendingGallery.length) {
          await Promise.all(
            pendingGallery.map((url) =>
              api('/api/products?images=1', { method: 'POST', body: JSON.stringify({ product_id: created.id, url }) }),
            ),
          ).catch(console.error);
        }
        // Flush any sizes added before the product existed.
        if (pendingVariants.length) {
          await Promise.all(
            pendingVariants.map((v) =>
              api('/api/products?variants=1', { method: 'POST', body: JSON.stringify({ product_id: created.id, name: v.name, price: Number(v.price) || 0, stock: Number(v.stock) || 0, image_url: v.image_url || null }) }),
            ),
          ).catch(console.error);
        }
      }
      setModalOpen(false);
      load();
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.save_failed'));
    } finally {
      setSaving(false);
    }
  };

  const removeProduct = async (p: Product) => {
    if (!confirm(t('menu.delete_product_confirm', { name: p.name }))) return;
    await api('/api/products', { method: 'DELETE', body: JSON.stringify({ id: p.id }) }).catch(console.error);
    load();
  };

  const toggleAvailable = async (p: Product) => {
    await api('/api/products', {
      method: 'PUT',
      body: JSON.stringify({ id: p.id, is_available: !p.is_available }),
    }).catch(console.error);
    load();
  };

  const addCategory = async () => {
    if (!newCat.name.trim()) return;
    await api('/api/categories', { method: 'POST', body: JSON.stringify(newCat) }).catch(console.error);
    setNewCat({ name: '', icon: '🍽️', image_url: '' });
    load();
  };

  const toggleCategory = async (c: Category) => {
    await api('/api/categories', { method: 'PUT', body: JSON.stringify({ id: c.id, is_active: !c.is_active }) }).catch(console.error);
    load();
  };

  const removeCategory = async (c: Category) => {
    if (!confirm(t('menu.delete_category_confirm', { name: c.name }))) return;
    await api('/api/categories', { method: 'DELETE', body: JSON.stringify({ id: c.id }) }).catch(console.error);
    load();
  };

  /** "All" isn't a real category row, so its photo lives on settings
   *  (all_category_image_url) instead of a per-category upload. Uses the
   *  shared settings cache (setCachedSettings) so the change shows up live
   *  on the e-menu too, same as a logo/name change on the Settings page. */
  const uploadAllCategoryImage = async (file: File) => {
    setUploadingAllIcon(true);
    setError('');
    try {
      file = await optimizeImage(file, 600);
      const base64: string = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(',')[1]);
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const { data: sessionData } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      const res = await fetch('/api/upload', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        body: JSON.stringify({ fileName: file.name, fileBase64: base64, contentType: file.type, folder: 'Categories' }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || t('common.upload_failed'));
      const updated = await api<Settings>('/api/settings', { method: 'PUT', body: JSON.stringify({ all_category_image_url: data.url }) });
      if (updated) setCachedSettings(updated);
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.upload_failed'));
    } finally {
      setUploadingAllIcon(false);
    }
  };

  /** Shared with both the "new category" form (target 'new') and an
   *  existing category's own square swatch (target = that category's id). */
  const uploadCategoryPhoto = async (file: File, target: 'new' | number) => {
    setUploadingCategoryPhoto(target);
    setError('');
    try {
      file = await optimizeImage(file, 600);
      const base64: string = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(',')[1]);
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const { data: sessionData } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      const res = await fetch('/api/upload', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        body: JSON.stringify({ fileName: file.name, fileBase64: base64, contentType: file.type, folder: 'Categories' }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || t('common.upload_failed'));

      if (target === 'new') {
        setNewCat((c) => ({ ...c, image_url: data.url }));
      } else {
        await api('/api/categories', { method: 'PUT', body: JSON.stringify({ id: target, image_url: data.url }) });
        load();
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.upload_failed'));
    } finally {
      setUploadingCategoryPhoto(null);
    }
  };

  /** Promo banners have no separate "fill in a form, then save" step —
   *  picking a file uploads it and creates the row in one go, since the
   *  image is the only real field (any offer text lives inside the image
   *  itself, there's nothing else to type). */
  const uploadPromotionImage = async (file: File) => {
    setUploadingPromotion(true);
    setError('');
    try {
      file = await optimizeImage(file, 1600);
      const base64: string = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(',')[1]);
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const { data: sessionData } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      const res = await fetch('/api/upload', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        body: JSON.stringify({ fileName: file.name, fileBase64: base64, contentType: file.type, folder: 'Banniere' }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || t('common.upload_failed'));
      await api('/api/categories', {
        method: 'POST',
        body: JSON.stringify({ type: 'promotion', image_url: data.url, sort_order: promotions.length }),
      });
      load();
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.upload_failed'));
    } finally {
      setUploadingPromotion(false);
    }
  };

  const togglePromotionActive = async (p: Promotion) => {
    await api('/api/categories', { method: 'PUT', body: JSON.stringify({ id: p.id, type: 'promotion', is_active: !p.is_active }) }).catch(console.error);
    load();
  };

  const removePromotion = async (p: Promotion) => {
    if (!confirm(t('menu.delete_banner_confirm'))) return;
    await api('/api/categories', { method: 'DELETE', body: JSON.stringify({ id: p.id, type: 'promotion' }) }).catch(console.error);
    load();
  };

  const uploadImage = async (file: File) => {
    setUploading(true);
    setError('');
    try {
      file = await optimizeImage(file, 1200);
      const reader = new FileReader();
      reader.onload = async () => {
        try {
          const base64 = String(reader.result).split(',')[1];
          const { data: sessionData } = await supabase.auth.getSession();
          const token = sessionData.session?.access_token;
          const res = await fetch('/api/upload', {
            method: 'POST',
            headers: {
              'Content-Type': 'application/json',
              ...(token ? { Authorization: `Bearer ${token}` } : {}),
            },
            body: JSON.stringify({ fileName: file.name, fileBase64: base64, contentType: file.type, folder: 'Menu Triangle' }),
          });
          const data = await res.json();
          if (!res.ok) throw new Error(data.error || t('common.upload_failed'));
          setForm((f) => ({ ...f, image_url: data.url }));
        } catch (err) {
          setError(err instanceof Error ? err.message : t('common.upload_failed'));
        } finally {
          setUploading(false);
        }
      };
      reader.readAsDataURL(file);
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.upload_failed'));
      setUploading(false);
    }
  };

  /** Uploads to storage first, then either attaches to the saved product or
   *  queues the URL for a not-yet-created one (see `pendingGallery`). */
  const addGalleryFiles = async (files: FileList) => {
    setGalleryUploading(true);
    setError('');
    try {
      const { data: sessionData } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      for (const original of Array.from(files)) {
        const file = await optimizeImage(original, 1200);
        const base64: string = await new Promise((resolve, reject) => {
          const reader = new FileReader();
          reader.onload = () => resolve(String(reader.result).split(',')[1]);
          reader.onerror = reject;
          reader.readAsDataURL(file);
        });
        const res = await fetch('/api/upload', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
          body: JSON.stringify({ fileName: file.name, fileBase64: base64, contentType: file.type, folder: 'Menu Triangle' }),
        });
        const data = await res.json();
        if (!res.ok) throw new Error(data.error || t('common.upload_failed'));

        if (editing) {
          const saved = await api<ProductImage>('/api/products?images=1', {
            method: 'POST',
            body: JSON.stringify({ product_id: editing.id, url: data.url }),
          });
          setGallery((g) => [...g, saved]);
        } else {
          setPendingGallery((g) => [...g, data.url]);
        }
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.upload_failed'));
    } finally {
      setGalleryUploading(false);
    }
  };

  const removeGalleryImage = async (img: ProductImage) => {
    setGallery((g) => g.filter((x) => x.id !== img.id));
    await api('/api/products?images=1', { method: 'DELETE', body: JSON.stringify({ id: img.id }) }).catch(console.error);
  };

  const removePendingGallery = (url: string) => setPendingGallery((g) => g.filter((u) => u !== url));

  /** Adds a size to the product being edited — saved immediately if the
   *  product already exists (editing), queued in pendingVariants otherwise
   *  (new product, flushed by save() once the product is created). */
  const addVariant = async () => {
    const stockNum = Number(newVariant.stock);
    if (!newVariant.name.trim() || newVariant.price === '' || isNaN(Number(newVariant.price))) return;
    // Stock is mandatory for a size, like for any product.
    if (newVariant.stock === '' || !Number.isInteger(stockNum) || stockNum < 0) return;
    setSavingVariant(true);
    setError('');
    try {
      if (editing) {
        const saved = await api<ProductVariant>('/api/products?variants=1', {
          method: 'POST',
          body: JSON.stringify({ product_id: editing.id, name: newVariant.name.trim(), price: Number(newVariant.price), stock: stockNum, image_url: newVariant.image_url || null }),
        });
        setVariants((vs) => [...vs, saved]);
      } else {
        setPendingVariants((vs) => [...vs, { name: newVariant.name.trim(), price: newVariant.price, stock: String(stockNum), image_url: newVariant.image_url }]);
      }
      setNewVariant({ name: '', price: '', stock: '', image_url: '' });
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.save_failed'));
    } finally {
      setSavingVariant(false);
    }
  };

  const removeVariant = async (v: ProductVariant) => {
    setVariants((vs) => vs.filter((x) => x.id !== v.id));
    await api('/api/products?variants=1', { method: 'DELETE', body: JSON.stringify({ id: v.id }) }).catch(console.error);
  };

  /** Edits one size's stock in place (saved right away, like availability). */
  const updateVariantStock = async (v: ProductVariant, raw: string) => {
    const n = Number(raw);
    if (raw === '' || !Number.isInteger(n) || n < 0 || n === (v.stock ?? 0)) return;
    setVariants((vs) => vs.map((x) => (x.id === v.id ? { ...x, stock: n } : x)));
    await api('/api/products?variants=1', { method: 'PUT', body: JSON.stringify({ id: v.id, stock: n }) }).catch((err) => {
      console.error(err);
      setError(err instanceof Error ? err.message : t('common.save_failed'));
      setVariants((vs) => vs.map((x) => (x.id === v.id ? { ...x, stock: v.stock } : x)));
    });
  };

  /** Commits the stock typed in a size's field. Tracked, so saving the product
   *  can wait for it: tapping "Enregistrer" right after typing used to close
   *  the form and reload the list BEFORE this request finished, showing the
   *  old stock (0) even though it was saved a moment later. */
  const commitVariantStock = (v: ProductVariant) => {
    const raw = stockDraft[v.id];
    if (raw === undefined) return;
    setStockDraft((d) => {
      const { [v.id]: _drop, ...rest } = d;
      return rest;
    });
    const job: Promise<void> = updateVariantStock(v, raw).finally(() => stockSaves.current.delete(job));
    stockSaves.current.add(job);
  };

  const removePendingVariant = (idx: number) => setPendingVariants((vs) => vs.filter((_, i) => i !== idx));

  const toggleVariantAvailable = async (v: ProductVariant) => {
    setVariants((vs) => vs.map((x) => (x.id === v.id ? { ...x, is_available: !x.is_available } : x)));
    await api('/api/products?variants=1', { method: 'PUT', body: JSON.stringify({ id: v.id, is_available: !v.is_available }) }).catch(console.error);
  };

  /** Same upload flow as uploadSaucePhoto — a size's photo either patches
   *  an already-saved variant row directly, or (for a size added before the
   *  product exists) just fills in the pending row's image_url so save()
   *  carries it along when the size itself is flushed. */
  const uploadVariantPhoto = async (file: File, target: 'new' | number) => {
    setUploadingVariantPhoto(target);
    setError('');
    try {
      file = await optimizeImage(file, 600);
      const base64: string = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(',')[1]);
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const { data: sessionData } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      const res = await fetch('/api/upload', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        body: JSON.stringify({ fileName: file.name, fileBase64: base64, contentType: file.type, folder: 'Variants' }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || t('common.upload_failed'));

      if (target === 'new') {
        setNewVariant((v) => ({ ...v, image_url: data.url }));
      } else {
        const saved = await api<ProductVariant>('/api/products?variants=1', { method: 'PUT', body: JSON.stringify({ id: target, image_url: data.url }) });
        setVariants((vs) => vs.map((v) => (v.id === target ? saved : v)));
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.upload_failed'));
    } finally {
      setUploadingVariantPhoto(null);
    }
  };

  /** Shared with both the "new sauce" form (target 'new') and an existing
   *  sauce's own photo swatch (target = that sauce's id). */
  const uploadSaucePhoto = async (file: File, target: 'new' | number) => {
    setUploadingSaucePhoto(target);
    setError('');
    try {
      file = await optimizeImage(file, 600);
      const base64: string = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(',')[1]);
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const { data: sessionData } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      const res = await fetch('/api/upload', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        body: JSON.stringify({ fileName: file.name, fileBase64: base64, contentType: file.type, folder: 'Sauces' }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || t('common.upload_failed'));

      if (target === 'new') {
        setNewSauce((s) => ({ ...s, image_url: data.url }));
      } else {
        await api('/api/sauces', { method: 'PUT', body: JSON.stringify({ id: target, image_url: data.url }) });
        load();
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.upload_failed'));
    } finally {
      setUploadingSaucePhoto(null);
    }
  };

  const addSauce = async () => {
    if (!newSauce.name.trim()) return;
    setSavingSauce(true);
    try {
      await api('/api/sauces', {
        method: 'POST',
        body: JSON.stringify({ name: newSauce.name.trim(), price: Number(newSauce.price) || 0, image_url: newSauce.image_url || null }),
      });
      setNewSauce({ name: '', price: '', image_url: '' });
      load();
    } catch (err) {
      alert(err instanceof Error ? err.message : t('common.save_failed'));
    } finally {
      setSavingSauce(false);
    }
  };

  const toggleSauceActive = async (s: Sauce) => {
    await api('/api/sauces', { method: 'PUT', body: JSON.stringify({ id: s.id, is_active: !s.is_active }) }).catch(console.error);
    load();
  };

  const removeSauce = async (s: Sauce) => {
    if (!confirm(t('menu.delete_sauce_confirm', { name: s.name }))) return;
    await api('/api/sauces', { method: 'DELETE', body: JSON.stringify({ id: s.id }) }).catch(console.error);
    load();
  };

  /** Shared with both the "new supplement" form (target 'new') and an
   *  existing supplement's own photo swatch (target = that supplement's id). */
  const uploadSupplementPhoto = async (file: File, target: 'new' | number) => {
    setUploadingSupplementPhoto(target);
    setError('');
    try {
      file = await optimizeImage(file, 600);
      const base64: string = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result).split(',')[1]);
        reader.onerror = reject;
        reader.readAsDataURL(file);
      });
      const { data: sessionData } = await supabase.auth.getSession();
      const token = sessionData.session?.access_token;
      const res = await fetch('/api/upload', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        body: JSON.stringify({ fileName: file.name, fileBase64: base64, contentType: file.type, folder: 'Supplements' }),
      });
      const data = await res.json();
      if (!res.ok) throw new Error(data.error || t('common.upload_failed'));

      if (target === 'new') {
        setNewSupplement((s) => ({ ...s, image_url: data.url }));
      } else {
        await api('/api/sauces', { method: 'PUT', body: JSON.stringify({ id: target, type: 'supplement', image_url: data.url }) });
        load();
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : t('common.upload_failed'));
    } finally {
      setUploadingSupplementPhoto(null);
    }
  };

  const addSupplement = async () => {
    if (!newSupplement.name.trim()) return;
    setSavingSupplement(true);
    try {
      await api('/api/sauces', {
        method: 'POST',
        body: JSON.stringify({
          type: 'supplement',
          name: newSupplement.name.trim(),
          price: Number(newSupplement.price) || 0,
          image_url: newSupplement.image_url || null,
        }),
      });
      setNewSupplement({ name: '', price: '', image_url: '' });
      load();
    } catch (err) {
      alert(err instanceof Error ? err.message : t('common.save_failed'));
    } finally {
      setSavingSupplement(false);
    }
  };

  const toggleSupplementActive = async (s: Supplement) => {
    await api('/api/sauces', { method: 'PUT', body: JSON.stringify({ id: s.id, type: 'supplement', is_active: !s.is_active }) }).catch(console.error);
    load();
  };

  const removeSupplement = async (s: Supplement) => {
    if (!confirm(t('menu.delete_supplement_confirm', { name: s.name }))) return;
    await api('/api/sauces', { method: 'DELETE', body: JSON.stringify({ id: s.id, type: 'supplement' }) }).catch(console.error);
    load();
  };

  const toggleProductSauce = (id: number) =>
    setSelectedSauceIds((ids) => (ids.includes(id) ? ids.filter((x) => x !== id) : [...ids, id]));

  const toggleProductSupplement = (id: number) =>
    setSelectedSupplementIds((ids) => (ids.includes(id) ? ids.filter((x) => x !== id) : [...ids, id]));

  if (loading) return <Spinner label={t('menu.loading')} />;

  return (
    <div className="p-4 md:p-6">
      <div className="mb-5 flex flex-wrap items-center justify-between gap-3">
        <div>
          <h1 className="font-display text-2xl font-bold text-zinc-900 dark:text-zinc-100">{t('menu.title')}</h1>
          <p className="text-sm text-zinc-500 dark:text-zinc-400">{t('menu.stats', { products: products.length, categories: categories.length })}</p>
        </div>
        <button onClick={openAdd} className="flex items-center gap-2 rounded-xl bg-brand-500 px-4 py-2.5 text-sm font-bold text-white shadow-lg shadow-orange-500/30 transition hover:bg-brand-600">
          <Plus size={16} /> {t('menu.add_product')}
        </button>
      </div>

      {/* categories */}
      <div className="mb-6 rounded-2xl bg-white dark:bg-zinc-900 p-4 shadow-sm ring-1 ring-zinc-100 dark:ring-zinc-800">
        <h2 className="mb-1 font-display text-sm font-bold text-zinc-900 dark:text-zinc-100">{t('menu.categories')}</h2>
        <p className="mb-3 text-xs text-zinc-400 dark:text-zinc-500">{t('menu.categories.desc')}</p>
        <div className="flex flex-wrap items-center gap-2">
          <div className="flex items-center gap-2 rounded-full border border-zinc-200 dark:border-zinc-700 bg-white dark:bg-zinc-900 py-1.5 ps-1.5 pe-3 text-xs font-semibold text-zinc-700 dark:text-zinc-300">
            <label className="group relative h-7 w-7 shrink-0 cursor-pointer" title={t('menu.upload_all_tile')}>
              {settings?.all_category_image_url ? (
                <img src={settings.all_category_image_url} alt="" className="h-7 w-7 rounded-lg object-cover ring-1 ring-zinc-200 dark:ring-zinc-700" />
              ) : (
                <span className="flex h-7 w-7 items-center justify-center rounded-lg bg-zinc-50 dark:bg-zinc-800/60 text-sm ring-1 ring-zinc-200 dark:ring-zinc-700">✨</span>
              )}
              <div className="absolute inset-0 flex items-center justify-center rounded-lg bg-zinc-900/0 text-transparent transition group-hover:bg-zinc-900/40 group-hover:text-white">
                {uploadingAllIcon ? <span className="text-[8px] font-bold">…</span> : <Pencil size={10} />}
              </div>
              <input
                type="file"
                accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
                className="hidden"
                onChange={(e) => e.target.files?.[0] && uploadAllCategoryImage(e.target.files[0])}
              />
            </label>
            <span>{t('menu.all')}</span>
          </div>
          {categories.map((c) => (
            <div key={c.id} className={`flex items-center gap-2 rounded-full border py-1.5 ps-1.5 pe-1.5 text-xs font-semibold ${c.is_active ? 'border-zinc-200 dark:border-zinc-700 bg-white dark:bg-zinc-900 text-zinc-700 dark:text-zinc-300' : 'border-dashed border-zinc-200 dark:border-zinc-700 bg-zinc-50 dark:bg-zinc-800/60 text-zinc-400 dark:text-zinc-500'}`}>
              <label className="group relative h-7 w-7 shrink-0 cursor-pointer" title={t('menu.upload_photo')}>
                {c.image_url ? (
                  <img src={c.image_url} alt="" className={`h-7 w-7 rounded-lg object-cover ring-1 ring-zinc-200 dark:ring-zinc-700 ${c.is_active ? '' : 'opacity-40 grayscale'}`} />
                ) : (
                  <span className={`flex h-7 w-7 items-center justify-center rounded-lg bg-zinc-50 dark:bg-zinc-800/60 text-sm ring-1 ring-zinc-200 dark:ring-zinc-700 ${c.is_active ? '' : 'opacity-40'}`}>{c.icon}</span>
                )}
                <div className="absolute inset-0 flex items-center justify-center rounded-lg bg-zinc-900/0 text-transparent transition group-hover:bg-zinc-900/40 group-hover:text-white">
                  {uploadingCategoryPhoto === c.id ? <span className="text-[8px] font-bold">…</span> : <Pencil size={10} />}
                </div>
                <input
                  type="file"
                  accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
                  className="hidden"
                  onChange={(e) => e.target.files?.[0] && uploadCategoryPhoto(e.target.files[0], c.id)}
                />
              </label>
              <span>{c.name}</span>
              <button onClick={() => toggleCategory(c)} title={c.is_active ? t('menu.deactivate') : t('menu.activate')} className={`h-2 w-2 rounded-full ${c.is_active ? 'bg-brand-500' : 'bg-zinc-300'}`} />
              <button onClick={() => removeCategory(c)} className="text-zinc-300 dark:text-zinc-600 hover:text-red-500"><Trash2 size={12} /></button>
            </div>
          ))}
          <div className="flex items-center gap-1.5">
            <label className="group relative h-7 w-7 shrink-0 cursor-pointer" title={t('menu.optional_photo')}>
              {newCat.image_url ? (
                <img src={newCat.image_url} alt="" className="h-7 w-7 rounded-lg object-cover ring-1 ring-zinc-200 dark:ring-zinc-700" />
              ) : (
                <span className="flex h-7 w-7 items-center justify-center rounded-lg border border-dashed border-zinc-300 text-zinc-300 dark:text-zinc-600">
                  <ImagePlus size={12} />
                </span>
              )}
              <div className="absolute inset-0 flex items-center justify-center rounded-lg bg-zinc-900/0 text-transparent transition group-hover:bg-zinc-900/40 group-hover:text-white">
                {uploadingCategoryPhoto === 'new' ? <span className="text-[8px] font-bold">…</span> : <Pencil size={10} />}
              </div>
              <input
                type="file"
                accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
                className="hidden"
                onChange={(e) => e.target.files?.[0] && uploadCategoryPhoto(e.target.files[0], 'new')}
              />
            </label>
            <input value={newCat.icon} onChange={(e) => setNewCat({ ...newCat, icon: e.target.value })} className="w-12 rounded-lg border border-zinc-200 dark:border-zinc-700 px-2 py-1.5 text-center text-xs" maxLength={4} />
            <input value={newCat.name} onChange={(e) => setNewCat({ ...newCat, name: e.target.value })} placeholder={t('menu.new_category')} className="w-36 rounded-lg border border-zinc-200 dark:border-zinc-700 px-3 py-1.5 text-xs outline-none focus:border-brand-400" />
            <button onClick={addCategory} className="rounded-lg bg-zinc-900 px-3 py-1.5 text-xs font-bold text-white hover:bg-zinc-800">{t('menu.add')}</button>
          </div>
        </div>
      </div>

      {/* promo banners */}
      <div className="mb-6 rounded-2xl bg-white dark:bg-zinc-900 p-4 shadow-sm ring-1 ring-zinc-100 dark:ring-zinc-800">
        <h2 className="mb-1 font-display text-sm font-bold text-zinc-900 dark:text-zinc-100">{t('menu.promo_banners')}</h2>
        <p className="mb-3 text-xs text-zinc-400 dark:text-zinc-500">{t('menu.promo_banners.desc')}</p>
        <div className="flex flex-wrap items-start gap-3">
          {promotions.map((p) => (
            <div key={p.id} className="flex flex-col items-center gap-1.5">
              <div className={`h-16 w-28 overflow-hidden rounded-xl ring-1 ring-zinc-200 dark:ring-zinc-700 ${p.is_active ? '' : 'opacity-40 grayscale'}`}>
                <img src={p.image_url} alt="" className="h-full w-full object-cover" />
              </div>
              <div className="flex w-28 flex-wrap items-center justify-center gap-1.5">
                <select
                  value={p.link_product_id ?? ''}
                  title={t('menu.promo_link')}
                  onChange={async (e) => {
                    const v = e.target.value ? Number(e.target.value) : null;
                    await api('/api/categories', { method: 'PUT', body: JSON.stringify({ id: p.id, type: 'promotion', link_product_id: v }) }).catch(console.error);
                    setPromotions((ps) => ps.map((x) => (x.id === p.id ? { ...x, link_product_id: v } : x)));
                  }}
                  className="w-full rounded-lg border border-zinc-200 bg-white px-1 py-1 text-[10px] text-zinc-600 outline-none dark:border-zinc-700 dark:bg-zinc-900 dark:text-zinc-300"
                >
                  <option value="">{t('menu.promo_link')}: {t('menu.promo_link.none')}</option>
                  {[...products].sort((x, y) => Number(!!y.is_pack) - Number(!!x.is_pack)).map((pr) => <option key={pr.id} value={pr.id}>{pr.is_pack ? '📦 ' : ''}{pr.name}</option>)}
                </select>
                <button onClick={() => togglePromotionActive(p)} title={p.is_active ? t('menu.hide_from_menu') : t('menu.show_on_menu')} className={`rounded-full px-2 py-0.5 text-[9px] font-bold ${p.is_active ? 'bg-brand-50 text-brand-700' : 'bg-zinc-100 dark:bg-zinc-800 text-zinc-400 dark:text-zinc-500'}`}>
                  {p.is_active ? t('menu.visible') : t('menu.hidden')}
                </button>
                <button onClick={() => removePromotion(p)} className="text-zinc-300 dark:text-zinc-600 hover:text-red-500"><Trash2 size={11} /></button>
              </div>
            </div>
          ))}
          <label className="flex h-16 w-28 cursor-pointer flex-col items-center justify-center gap-1 rounded-xl border-2 border-dashed border-zinc-200 dark:border-zinc-700 text-zinc-400 dark:text-zinc-500 transition hover:border-brand-300 hover:text-brand-500">
            {uploadingPromotion ? (
              <span className="text-[10px] font-bold">{t('menu.uploading')}</span>
            ) : (
              <>
                <ImagePlus size={16} />
                <span className="text-[9px] font-bold">{t('menu.add_banner')}</span>
              </>
            )}
            <input
              type="file"
              accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
              className="hidden"
              onChange={(e) => e.target.files?.[0] && uploadPromotionImage(e.target.files[0])}
            />
          </label>
        </div>
      </div>

      {/* sauces */}
      <div className="mb-6 rounded-2xl bg-white dark:bg-zinc-900 p-4 shadow-sm ring-1 ring-zinc-100 dark:ring-zinc-800">
        <h2 className="mb-1 font-display text-sm font-bold text-zinc-900 dark:text-zinc-100">{t('menu.sauces')}</h2>
        <p className="mb-3 text-xs text-zinc-400 dark:text-zinc-500">{t('menu.sauces.desc')}</p>
        <div className="flex flex-wrap items-start gap-3">
          {sauces.map((s) => (
            <div key={s.id} className="flex w-20 flex-col items-center gap-1.5 text-center">
              <label className="group relative h-16 w-16 cursor-pointer">
                {s.image_url ? (
                  <img src={s.image_url} alt="" className={`h-16 w-16 rounded-full object-cover ring-1 ring-zinc-200 dark:ring-zinc-700 ${s.is_active ? '' : 'opacity-40 grayscale'}`} />
                ) : (
                  <div className={`flex h-16 w-16 items-center justify-center rounded-full bg-zinc-50 dark:bg-zinc-800/60 text-zinc-300 dark:text-zinc-600 ring-1 ring-zinc-200 dark:ring-zinc-700 ${s.is_active ? '' : 'opacity-40'}`}>
                    <ImagePlus size={18} />
                  </div>
                )}
                <div className="absolute inset-0 flex items-center justify-center rounded-full bg-zinc-900/0 text-transparent transition group-hover:bg-zinc-900/40 group-hover:text-white">
                  {uploadingSaucePhoto === s.id ? <span className="text-[9px] font-bold">…</span> : <Pencil size={13} />}
                </div>
                <input
                  type="file"
                  accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
                  className="hidden"
                  onChange={(e) => e.target.files?.[0] && uploadSaucePhoto(e.target.files[0], s.id)}
                />
              </label>
              <p className="truncate text-[11px] font-bold text-zinc-700 dark:text-zinc-300">{s.name}</p>
              {s.price > 0 && <p className="-mt-1 text-[10px] text-zinc-400 dark:text-zinc-500">+{money(s.price)}</p>}
              <button onClick={() => toggleSauceActive(s)} title={s.is_active ? t('menu.hide_from_menu') : t('menu.show_on_menu')} className={`rounded-full px-2 py-0.5 text-[9px] font-bold ${s.is_active ? 'bg-brand-50 text-brand-700' : 'bg-zinc-100 dark:bg-zinc-800 text-zinc-400 dark:text-zinc-500'}`}>
                {s.is_active ? t('menu.visible') : t('menu.hidden')}
              </button>
              <button onClick={() => removeSauce(s)} className="text-zinc-300 dark:text-zinc-600 hover:text-red-500"><Trash2 size={11} /></button>
            </div>
          ))}
          {sauces.length === 0 && <p className="text-xs text-zinc-400 dark:text-zinc-500">{t('menu.no_sauces')}</p>}
        </div>

        <div className="mt-4 flex items-end gap-2 border-t border-zinc-50 pt-3">
          <label className="group relative h-12 w-12 shrink-0 cursor-pointer">
            {newSauce.image_url ? (
              <img src={newSauce.image_url} alt="" className="h-12 w-12 rounded-full object-cover ring-1 ring-zinc-200 dark:ring-zinc-700" />
            ) : (
              <div className="flex h-12 w-12 items-center justify-center rounded-full border border-dashed border-zinc-300 bg-zinc-50 dark:bg-zinc-800/60 text-zinc-300 dark:text-zinc-600">
                <ImagePlus size={16} />
              </div>
            )}
            <input
              type="file"
              accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
              className="hidden"
              onChange={(e) => e.target.files?.[0] && uploadSaucePhoto(e.target.files[0], 'new')}
            />
          </label>
          <input value={newSauce.name} onChange={(e) => setNewSauce({ ...newSauce, name: e.target.value })} placeholder={t('menu.new_sauce')} className="w-32 rounded-lg border border-zinc-200 dark:border-zinc-700 px-3 py-1.5 text-xs outline-none focus:border-brand-400" />
          <input value={newSauce.price} onChange={(e) => setNewSauce({ ...newSauce, price: e.target.value })} type="number" step="0.10" min="0" placeholder={t('menu.extra_price')} className="w-20 rounded-lg border border-zinc-200 dark:border-zinc-700 px-3 py-1.5 text-xs outline-none focus:border-brand-400" />
          <button onClick={addSauce} disabled={savingSauce || uploadingSaucePhoto === 'new'} className="rounded-lg bg-zinc-900 px-3 py-1.5 text-xs font-bold text-white hover:bg-zinc-800 disabled:opacity-60">{t('menu.add')}</button>
        </div>
      </div>

      {/* supplements */}
      <div className="mb-6 rounded-2xl bg-white dark:bg-zinc-900 p-4 shadow-sm ring-1 ring-zinc-100 dark:ring-zinc-800">
        <h2 className="mb-1 font-display text-sm font-bold text-zinc-900 dark:text-zinc-100">{t('menu.supplements')}</h2>
        <p className="mb-3 text-xs text-zinc-400 dark:text-zinc-500">{t('menu.supplements.desc')}</p>
        <div className="flex flex-wrap items-start gap-3">
          {supplements.map((s) => (
            <div key={s.id} className="flex w-20 flex-col items-center gap-1.5 text-center">
              <label className="group relative h-16 w-16 cursor-pointer">
                {s.image_url ? (
                  <img src={s.image_url} alt="" className={`h-16 w-16 rounded-full object-cover ring-1 ring-zinc-200 dark:ring-zinc-700 ${s.is_active ? '' : 'opacity-40 grayscale'}`} />
                ) : (
                  <div className={`flex h-16 w-16 items-center justify-center rounded-full bg-zinc-50 dark:bg-zinc-800/60 text-zinc-300 dark:text-zinc-600 ring-1 ring-zinc-200 dark:ring-zinc-700 ${s.is_active ? '' : 'opacity-40'}`}>
                    <ImagePlus size={18} />
                  </div>
                )}
                <div className="absolute inset-0 flex items-center justify-center rounded-full bg-zinc-900/0 text-transparent transition group-hover:bg-zinc-900/40 group-hover:text-white">
                  {uploadingSupplementPhoto === s.id ? <span className="text-[9px] font-bold">…</span> : <Pencil size={13} />}
                </div>
                <input
                  type="file"
                  accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
                  className="hidden"
                  onChange={(e) => e.target.files?.[0] && uploadSupplementPhoto(e.target.files[0], s.id)}
                />
              </label>
              <p className="truncate text-[11px] font-bold text-zinc-700 dark:text-zinc-300">{s.name}</p>
              {s.price > 0 && <p className="-mt-1 text-[10px] text-zinc-400 dark:text-zinc-500">+{money(s.price)}</p>}
              <button onClick={() => toggleSupplementActive(s)} title={s.is_active ? t('menu.hide_from_menu') : t('menu.show_on_menu')} className={`rounded-full px-2 py-0.5 text-[9px] font-bold ${s.is_active ? 'bg-brand-50 text-brand-700' : 'bg-zinc-100 dark:bg-zinc-800 text-zinc-400 dark:text-zinc-500'}`}>
                {s.is_active ? t('menu.visible') : t('menu.hidden')}
              </button>
              <button onClick={() => removeSupplement(s)} className="text-zinc-300 dark:text-zinc-600 hover:text-red-500"><Trash2 size={11} /></button>
            </div>
          ))}
          {supplements.length === 0 && <p className="text-xs text-zinc-400 dark:text-zinc-500">{t('menu.no_supplements')}</p>}
        </div>

        <div className="mt-4 flex items-end gap-2 border-t border-zinc-50 pt-3">
          <label className="group relative h-12 w-12 shrink-0 cursor-pointer">
            {newSupplement.image_url ? (
              <img src={newSupplement.image_url} alt="" className="h-12 w-12 rounded-full object-cover ring-1 ring-zinc-200 dark:ring-zinc-700" />
            ) : (
              <div className="flex h-12 w-12 items-center justify-center rounded-full border border-dashed border-zinc-300 bg-zinc-50 dark:bg-zinc-800/60 text-zinc-300 dark:text-zinc-600">
                <ImagePlus size={16} />
              </div>
            )}
            <input
              type="file"
              accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
              className="hidden"
              onChange={(e) => e.target.files?.[0] && uploadSupplementPhoto(e.target.files[0], 'new')}
            />
          </label>
          <input value={newSupplement.name} onChange={(e) => setNewSupplement({ ...newSupplement, name: e.target.value })} placeholder={t('menu.new_supplement')} className="w-32 rounded-lg border border-zinc-200 dark:border-zinc-700 px-3 py-1.5 text-xs outline-none focus:border-brand-400" />
          <input value={newSupplement.price} onChange={(e) => setNewSupplement({ ...newSupplement, price: e.target.value })} type="number" step="0.10" min="0" placeholder={t('menu.extra_price')} className="w-20 rounded-lg border border-zinc-200 dark:border-zinc-700 px-3 py-1.5 text-xs outline-none focus:border-brand-400" />
          <button onClick={addSupplement} disabled={savingSupplement || uploadingSupplementPhoto === 'new'} className="rounded-lg bg-zinc-900 px-3 py-1.5 text-xs font-bold text-white hover:bg-zinc-800 disabled:opacity-60">{t('menu.add')}</button>
        </div>
      </div>

      {/* products */}
      <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-3">
        {products.map((p) => (
          <div key={p.id} className="flex gap-3 rounded-2xl bg-white dark:bg-zinc-900 p-3 shadow-sm ring-1 ring-zinc-100 dark:ring-zinc-800">
            <img src={p.image_url || '/images/menu/classic-burger.jpg'} alt="" className="h-20 w-20 shrink-0 rounded-xl object-cover" />
            <div className="min-w-0 flex-1">
              <div className="flex items-start justify-between gap-2">
                <p className="truncate text-sm font-bold text-zinc-900 dark:text-zinc-100">{p.is_pack && <Package size={13} className="me-1 inline text-brand-500" />}{p.name}</p>
                <span className="shrink-0 font-display text-sm font-bold text-burnt">{money(p.price)}</span>
              </div>
              <p className="text-[11px] text-zinc-400 dark:text-zinc-500">{catName(p.category_id)} · {t('menu.stock')} {p.stock}</p>
              <div className="mt-2 flex items-center gap-1.5">
                <button
                  onClick={() => toggleAvailable(p)}
                  className={`rounded-full px-2.5 py-1 text-[10px] font-bold ${p.is_available ? 'bg-brand-50 text-brand-700' : 'bg-zinc-100 dark:bg-zinc-800 text-zinc-400 dark:text-zinc-500'}`}
                >
                  {p.is_available ? t('menu.available') : t('menu.hidden')}
                </button>
                {p.is_pack && (
                  <button
                    title={copiedPackId === p.id ? t('menu.pack.copied') : t('menu.pack.copy_link')}
                    aria-label={t('menu.pack.copy_link')}
                    onClick={() => {
                      navigator.clipboard?.writeText(`${window.location.origin}/?pack=${p.id}`).then(() => {
                        setCopiedPackId(p.id);
                        setTimeout(() => setCopiedPackId((c) => (c === p.id ? null : c)), 2000);
                      }).catch(() => {});
                    }}
                    className={`rounded-lg p-1.5 hover:bg-zinc-50 ${copiedPackId === p.id ? 'text-green-600' : 'text-zinc-400 hover:text-brand-600 dark:text-zinc-500'}`}
                  ><Link2 size={14} /></button>
                )}
                <button onClick={() => openEdit(p)} className="ms-auto rounded-lg p-1.5 text-zinc-400 dark:text-zinc-500 hover:bg-zinc-50 hover:text-brand-600"><Pencil size={14} /></button>
                <button onClick={() => removeProduct(p)} className="rounded-lg p-1.5 text-zinc-400 dark:text-zinc-500 hover:bg-red-50 hover:text-red-500"><Trash2 size={14} /></button>
              </div>
            </div>
          </div>
        ))}
      </div>

      {/* product modal */}
      <Modal open={modalOpen} onClose={() => setModalOpen(false)} title={editing ? t('menu.edit_product') : t('menu.new_product')}>
        <div className="space-y-3">
          <input value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} placeholder={t('menu.product_name')} className="w-full rounded-xl border border-zinc-200 dark:border-zinc-700 px-3.5 py-2.5 text-sm outline-none focus:border-brand-400 focus:ring-2 focus:ring-brand-100" />
          <textarea value={form.description} onChange={(e) => setForm({ ...form, description: e.target.value })} placeholder={t('menu.description')} rows={2} className="w-full resize-none rounded-xl border border-zinc-200 dark:border-zinc-700 px-3.5 py-2.5 text-sm outline-none focus:border-brand-400 focus:ring-2 focus:ring-brand-100" />
          <div className="grid grid-cols-3 gap-2">
            <div>
              <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.price')}</label>
              <input value={form.price} onChange={(e) => setForm({ ...form, price: e.target.value })} type="number" step="0.10" min="0" className="w-full rounded-xl border border-zinc-200 dark:border-zinc-700 px-3 py-2.5 text-sm outline-none focus:border-brand-400" />
            </div>
            <div>
              <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.stock_label')}</label>
              {variants.length + pendingVariants.length > 0 ? (
                <p className="rounded-xl bg-zinc-50 dark:bg-zinc-800/60 px-3 py-2.5 text-[11px] leading-snug text-zinc-500 dark:text-zinc-400">
                  {t('menu.variant_stock.hint')}
                </p>
              ) : (
                <input value={form.stock} onChange={(e) => setForm({ ...form, stock: e.target.value })} type="number" min="0" className="w-full rounded-xl border border-zinc-200 dark:border-zinc-700 px-3 py-2.5 text-sm outline-none focus:border-brand-400" />
              )}
            </div>
            <div>
              <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.category')}</label>
              <select value={form.category_id} onChange={(e) => setForm({ ...form, category_id: e.target.value })} className="w-full rounded-xl border border-zinc-200 dark:border-zinc-700 bg-white dark:bg-zinc-900 px-2 py-2.5 text-sm outline-none focus:border-brand-400">
                <option value="">{t('menu.none')}</option>
                {categories.map((c) => <option key={c.id} value={c.id}>{c.icon} {c.name}</option>)}
              </select>
            </div>
          </div>

          <div>
            <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.badge')}</label>
            <select value={form.badge} onChange={(e) => setForm({ ...form, badge: e.target.value })} className="w-full rounded-xl border border-zinc-200 dark:border-zinc-700 bg-white dark:bg-zinc-900 px-2 py-2.5 text-sm outline-none focus:border-brand-400">
              <option value="">{t('menu.badge.none')}</option>
              <option value="popular">🔥 {t('shop.badge.popular')}</option>
              <option value="new">✨ {t('shop.badge.new')}</option>
              <option value="limited">⭐ {t('shop.badge.limited')}</option>
            </select>
          </div>

          {/* PACK: one product, one price, made of several other products */}
          <div className="rounded-2xl border border-orange-500/30 bg-orange-500/[0.05] p-3">
            <label className="flex cursor-pointer items-center gap-2.5">
              <input type="checkbox" checked={form.is_pack} onChange={(e) => setForm({ ...form, is_pack: e.target.checked })} className="h-4 w-4 accent-orange-500" />
              <Package size={15} className="text-brand-500" />
              <span className="text-sm font-bold text-zinc-800 dark:text-zinc-100">{t('menu.pack.toggle')}</span>
            </label>
            {form.is_pack && (() => {
              /** Price of one line: the chosen size's own price when it has one. */
              const unitOf = (l: PackLine) => {
                const p = products.find((x) => x.id === l.product_id);
                if (!p) return 0;
                const size = l.variant_id ? (p.variants ?? []).find((v) => v.id === l.variant_id) : null;
                return size ? Number(size.price) : unitPriceOf(p);
              };
              const labelOf = (l: PackLine) => {
                const p = products.find((x) => x.id === l.product_id);
                const size = p && l.variant_id ? (p.variants ?? []).find((v) => v.id === l.variant_id) : null;
                return p ? (size ? `${p.name} · ${size.name}` : p.name) : `#${l.product_id}`;
              };
              // Every product — and EVERY SIZE of a product that has sizes —
              // is its own choice, so "Coca 33cl" and "Coca 1L" can each go
              // in a pack (even both).
              const options: { key: string; product_id: number; variant_id: number | null; label: string; price: number }[] = [];
              for (const p of products) {
                if (p.is_pack || p.id === editing?.id) continue;
                const sizes = (p.variants ?? []).filter((v) => v.is_available);
                if (sizes.length) {
                  for (const v of sizes) options.push({ key: `${p.id}:${v.id}`, product_id: p.id, variant_id: v.id, label: `${p.name} · ${v.name}`, price: Number(v.price) });
                } else {
                  options.push({ key: `${p.id}:0`, product_id: p.id, variant_id: null, label: p.name, price: p.price });
                }
              }
              const candidates = options.filter((o) => !packLines.some((l) => lineKey(l) === o.key));
              const value = packLines.reduce((n, l) => n + unitOf(l) * l.quantity, 0);
              const price = Number(form.price) || 0;
              const saving = value - price;
              return (
                <div className="mt-3 space-y-2">
                  <p className="text-[11px] leading-snug text-zinc-500 dark:text-zinc-400">{t('menu.pack.hint')}</p>
                  <p className="text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.pack.items')}</p>
                  {packLines.map((l) => (
                    <div key={lineKey(l)} className="flex items-center gap-2 rounded-xl bg-white px-2.5 py-1.5 ring-1 ring-zinc-200 dark:bg-zinc-900 dark:ring-zinc-700">
                      <span className="min-w-0 flex-1 truncate text-sm font-semibold text-zinc-800 dark:text-zinc-100">{labelOf(l)}</span>
                      <span className="shrink-0 text-[11px] text-zinc-400">{money(unitOf(l))}</span>
                      <input
                        type="number" min={1} max={20} value={l.quantity}
                        onChange={(e) => {
                          const q = Math.max(1, Math.min(20, Math.floor(Number(e.target.value) || 1)));
                          setPackLines((ls) => ls.map((x) => (lineKey(x) === lineKey(l) ? { ...x, quantity: q } : x)));
                        }}
                        className="w-14 rounded-lg border border-zinc-200 bg-white px-2 py-1 text-center text-sm outline-none focus:border-brand-400 dark:border-zinc-700 dark:bg-zinc-900"
                      />
                      <button type="button" onClick={() => setPackLines((ls) => ls.filter((x) => lineKey(x) !== lineKey(l)))} className="text-zinc-300 hover:text-red-500 dark:text-zinc-600"><X size={14} /></button>
                    </div>
                  ))}
                  {packLines.length < 12 && (
                    <select
                      value=""
                      onChange={(e) => {
                        const o = options.find((x) => x.key === e.target.value);
                        if (o) setPackLines((ls) => [...ls, { product_id: o.product_id, variant_id: o.variant_id, quantity: 1 }]);
                      }}
                      className="w-full rounded-xl border border-dashed border-orange-500/50 bg-white px-2 py-2 text-sm text-zinc-500 outline-none focus:border-brand-400 dark:bg-zinc-900"
                    >
                      <option value="">{t('menu.pack.add_item')}</option>
                      {candidates.map((o) => <option key={o.key} value={o.key}>{o.label} — {money(o.price)}</option>)}
                    </select>
                  )}
                  {packLines.length > 0 && (
                    <div className="flex items-center justify-between rounded-xl bg-white px-3 py-2 text-xs ring-1 ring-zinc-200 dark:bg-zinc-900 dark:ring-zinc-700">
                      <span className="text-zinc-500 dark:text-zinc-400">{t('menu.pack.value')} <b className="text-zinc-800 dark:text-zinc-100">{money(value)}</b></span>
                      <span className={saving > 0 ? 'font-bold text-green-600' : 'font-bold text-red-500'}>{t('menu.pack.savings')}: {money(saving)}</span>
                    </div>
                  )}
                </div>
              );
            })()}
          </div>

          <div>
            <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.photo')}</label>
            <input
              value={form.image_url}
              onChange={(e) => setForm({ ...form, image_url: e.target.value })}
              placeholder={t('menu.photo.placeholder')}
              className="mb-2 w-full rounded-xl border border-zinc-200 dark:border-zinc-700 px-3.5 py-2.5 text-sm outline-none focus:border-brand-400 focus:ring-2 focus:ring-brand-100"
            />
            <div className="flex items-center gap-3">
              {form.image_url ? (
                <img src={form.image_url} alt="" className="h-14 w-14 rounded-xl object-cover ring-1 ring-zinc-200 dark:ring-zinc-700" />
              ) : (
                <div className="flex h-14 w-14 items-center justify-center rounded-xl bg-zinc-50 dark:bg-zinc-800/60 text-zinc-300 dark:text-zinc-600"><ImagePlus size={20} /></div>
              )}
              <label className="cursor-pointer rounded-xl border border-zinc-200 dark:border-zinc-700 px-3 py-2 text-xs font-bold text-zinc-600 dark:text-zinc-300 hover:bg-zinc-50">
                {uploading ? t('menu.uploading') : t('menu.upload_image')}
                <input type="file" accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff" className="hidden" onChange={(e) => e.target.files?.[0] && uploadImage(e.target.files[0])} />
              </label>
            </div>
          </div>

          <div>
            <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.gallery')}</label>
            <div className="flex flex-wrap items-center gap-2">
              {gallery.map((img) => (
                <div key={img.id} className="group relative h-16 w-16 shrink-0">
                  <img src={img.url} alt="" className="h-16 w-16 rounded-xl object-cover ring-1 ring-zinc-200 dark:ring-zinc-700" />
                  <button
                    onClick={() => removeGalleryImage(img)}
                    className="absolute -end-1.5 -top-1.5 flex h-5 w-5 items-center justify-center rounded-full bg-zinc-900 text-white shadow"
                    aria-label={t('menu.remove_photo')}
                  >
                    <X size={11} />
                  </button>
                </div>
              ))}
              {pendingGallery.map((url) => (
                <div key={url} className="group relative h-16 w-16 shrink-0">
                  <img src={url} alt="" className="h-16 w-16 rounded-xl object-cover ring-1 ring-zinc-200 dark:ring-zinc-700" />
                  <button
                    onClick={() => removePendingGallery(url)}
                    className="absolute -end-1.5 -top-1.5 flex h-5 w-5 items-center justify-center rounded-full bg-zinc-900 text-white shadow"
                    aria-label={t('menu.remove_photo')}
                  >
                    <X size={11} />
                  </button>
                </div>
              ))}
              <label className="flex h-16 w-16 shrink-0 cursor-pointer flex-col items-center justify-center gap-0.5 rounded-xl border border-dashed border-zinc-300 text-zinc-400 dark:text-zinc-500 hover:bg-zinc-50">
                <ImagePlus size={16} />
                <span className="text-[9px] font-bold">{galleryUploading ? '…' : t('menu.add')}</span>
                <input
                  type="file"
                  accept="image/*,.heic,.heif,.avif,.svg,.webp,.gif,.bmp,.tiff"
                  multiple
                  className="hidden"
                  onChange={(e) => e.target.files?.length && addGalleryFiles(e.target.files)}
                />
              </label>
            </div>
            <p className="mt-1.5 text-[10px] text-zinc-400 dark:text-zinc-500">{t('menu.gallery.desc')}</p>
          </div>

          <div>
            <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.variants')}</label>
            <p className="mb-2 text-[10px] text-zinc-400 dark:text-zinc-500">{t('menu.variants.desc')}</p>

            {(variants.length > 0 || pendingVariants.length > 0) && (
              <div className="mb-2 space-y-1.5">
                {variants.map((v) => (
                  <div key={v.id} className="flex items-center gap-2 rounded-lg bg-zinc-50 dark:bg-zinc-800/60 px-2.5 py-1.5">
                    <button
                      type="button"
                      onClick={() => toggleVariantAvailable(v)}
                      title={v.is_available ? t('menu.available') : t('menu.variant_unavailable')}
                      className={`h-2 w-2 shrink-0 rounded-full ${v.is_available ? 'bg-green-500' : 'bg-zinc-300 dark:bg-zinc-600'}`}
                    />
                    <label className="relative shrink-0 cursor-pointer">
                      {v.image_url ? (
                        <img src={v.image_url} alt="" className="h-8 w-8 object-contain" />
                      ) : (
                        <span className="flex h-8 w-8 items-center justify-center rounded-full bg-zinc-200 dark:bg-zinc-700 text-zinc-400 dark:text-zinc-500">
                          <Droplet size={13} />
                        </span>
                      )}
                      {uploadingVariantPhoto === v.id && (
                        <span className="absolute inset-0 flex items-center justify-center rounded-full bg-white/70 dark:bg-zinc-900/70 text-[9px] font-bold">…</span>
                      )}
                      <input
                        type="file"
                        accept="image/*"
                        className="hidden"
                        onChange={(e) => e.target.files?.[0] && uploadVariantPhoto(e.target.files[0], v.id)}
                      />
                    </label>
                    <span className="min-w-0 flex-1 truncate text-xs font-semibold text-zinc-700 dark:text-zinc-200">{v.name}</span>
                    <span className="text-xs text-zinc-400 dark:text-zinc-500">{money(Number(v.price))}</span>
                    <input
                      type="number"
                      min="0"
                      inputMode="numeric"
                      value={stockDraft[v.id] ?? String(v.stock ?? 0)}
                      onChange={(e) => setStockDraft((d) => ({ ...d, [v.id]: e.target.value }))}
                      aria-label={t('menu.variant_stock')}
                      title={t('menu.variant_stock')}
                      onBlur={() => commitVariantStock(v)}
                      className="w-14 shrink-0 rounded-md border border-zinc-200 dark:border-zinc-700 bg-white dark:bg-zinc-900 px-1.5 py-1 text-center text-xs font-bold tabular-nums outline-none focus:border-brand-400"
                    />
                    <button type="button" onClick={() => removeVariant(v)} className="text-zinc-300 dark:text-zinc-600 hover:text-red-500">
                      <X size={13} />
                    </button>
                  </div>
                ))}
                {pendingVariants.map((v, i) => (
                  <div key={`pending-${i}`} className="flex items-center gap-2 rounded-lg bg-zinc-50 dark:bg-zinc-800/60 px-2.5 py-1.5">
                    <span className="h-2 w-2 shrink-0 rounded-full bg-green-500" />
                    {v.image_url ? (
                      <img src={v.image_url} alt="" className="h-8 w-8 shrink-0 object-contain" />
                    ) : (
                      <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-zinc-200 dark:bg-zinc-700 text-zinc-400 dark:text-zinc-500">
                        <Droplet size={13} />
                      </span>
                    )}
                    <span className="min-w-0 flex-1 truncate text-xs font-semibold text-zinc-700 dark:text-zinc-200">{v.name}</span>
                    <span className="text-xs text-zinc-400 dark:text-zinc-500">{money(Number(v.price) || 0)}</span>
                    <span className="w-14 shrink-0 text-center text-xs font-bold tabular-nums text-zinc-500 dark:text-zinc-400" title={t('menu.variant_stock')}>{v.stock}</span>
                    <button type="button" onClick={() => removePendingVariant(i)} className="text-zinc-300 dark:text-zinc-600 hover:text-red-500">
                      <X size={13} />
                    </button>
                  </div>
                ))}
              </div>
            )}

            <div className="space-y-1.5">
            <div className="flex items-center gap-1.5">
              <label className="relative shrink-0 cursor-pointer">
                {newVariant.image_url ? (
                  <img src={newVariant.image_url} alt="" className="h-9 w-9 object-contain" />
                ) : (
                  <span className="flex h-9 w-9 items-center justify-center rounded-full bg-zinc-100 dark:bg-zinc-800 text-zinc-400 dark:text-zinc-500">
                    <Droplet size={15} />
                  </span>
                )}
                {uploadingVariantPhoto === 'new' && (
                  <span className="absolute inset-0 flex items-center justify-center rounded-full bg-white/70 dark:bg-zinc-900/70 text-[9px] font-bold">…</span>
                )}
                <input
                  type="file"
                  accept="image/*"
                  className="hidden"
                  onChange={(e) => e.target.files?.[0] && uploadVariantPhoto(e.target.files[0], 'new')}
                />
              </label>
              <input
                value={newVariant.name}
                onChange={(e) => setNewVariant((v) => ({ ...v, name: e.target.value }))}
                placeholder={t('menu.variant_name_placeholder')}
                className="min-w-0 flex-1 rounded-lg border border-zinc-200 dark:border-zinc-700 bg-white dark:bg-zinc-900 px-2.5 py-1.5 text-xs outline-none focus:border-brand-400"
              />
            </div>
            <div className="flex items-center gap-1.5">
              <input
                value={newVariant.price}
                onChange={(e) => setNewVariant((v) => ({ ...v, price: e.target.value }))}
                placeholder={t('menu.variant_price_placeholder')}
                inputMode="decimal"
                className="min-w-0 flex-1 rounded-lg border border-zinc-200 dark:border-zinc-700 bg-white dark:bg-zinc-900 px-2.5 py-1.5 text-xs outline-none focus:border-brand-400"
              />
              <input
                value={newVariant.stock}
                onChange={(e) => setNewVariant((v) => ({ ...v, stock: e.target.value }))}
                placeholder={t('menu.variant_stock')}
                type="number"
                min="0"
                inputMode="numeric"
                className="min-w-0 flex-1 rounded-lg border border-zinc-200 dark:border-zinc-700 bg-white dark:bg-zinc-900 px-2.5 py-1.5 text-xs outline-none focus:border-brand-400"
              />
              <button
                type="button"
                onClick={addVariant}
                disabled={savingVariant || !newVariant.name.trim() || newVariant.price === '' || newVariant.stock === ''}
                className="shrink-0 rounded-lg bg-zinc-900 dark:bg-zinc-100 px-3 py-1.5 text-xs font-bold text-white dark:text-zinc-900 disabled:opacity-40"
              >
                {t('menu.add')}
              </button>
            </div>
            </div>
          </div>

          <div>
            <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.sauces_offered')}</label>
            {sauces.length === 0 ? (
              <p className="text-xs text-zinc-400 dark:text-zinc-500">{t('menu.no_sauces_catalog')}</p>
            ) : (
              <div className="flex flex-wrap gap-2">
                {sauces.map((s) => {
                  const active = selectedSauceIds.includes(s.id);
                  return (
                    <button
                      key={s.id}
                      type="button"
                      onClick={() => toggleProductSauce(s.id)}
                      title={s.is_active ? undefined : t('menu.hidden_toggle_hint')}
                      className={`flex items-center gap-1.5 rounded-full border-2 py-1.5 ps-1.5 pe-3 text-xs font-bold transition ${
                        active ? 'border-brand-500 bg-brand-50 text-brand-700' : 'border-zinc-100 dark:border-zinc-800 bg-white dark:bg-zinc-900 text-zinc-500 dark:text-zinc-400 hover:border-zinc-200'
                      } ${s.is_active ? '' : 'opacity-50'}`}
                    >
                      {s.image_url ? (
                        <img src={s.image_url} alt="" className="h-6 w-6 rounded-full object-cover" />
                      ) : (
                        <span className="flex h-6 w-6 items-center justify-center rounded-full bg-zinc-100 dark:bg-zinc-800 text-zinc-400 dark:text-zinc-500"><Droplet size={12} /></span>
                      )}
                      {s.name}{s.price > 0 && <span className="opacity-60">+{money(s.price)}</span>}
                    </button>
                  );
                })}
              </div>
            )}
            <p className="mt-1.5 text-[10px] text-zinc-400 dark:text-zinc-500">{t('menu.sauces_pick_hint')}</p>
          </div>

          <div>
            <label className="mb-1 block text-[10px] font-bold uppercase text-zinc-400 dark:text-zinc-500">{t('menu.supplements_offered')}</label>
            {supplements.length === 0 ? (
              <p className="text-xs text-zinc-400 dark:text-zinc-500">{t('menu.no_supplements_catalog')}</p>
            ) : (
              <div className="flex flex-wrap gap-2">
                {supplements.map((s) => {
                  const active = selectedSupplementIds.includes(s.id);
                  return (
                    <button
                      key={s.id}
                      type="button"
                      onClick={() => toggleProductSupplement(s.id)}
                      title={s.is_active ? undefined : t('menu.hidden_toggle_hint')}
                      className={`flex items-center gap-1.5 rounded-full border-2 py-1.5 ps-1.5 pe-3 text-xs font-bold transition ${
                        active ? 'border-brand-500 bg-brand-50 text-brand-700' : 'border-zinc-100 dark:border-zinc-800 bg-white dark:bg-zinc-900 text-zinc-500 dark:text-zinc-400 hover:border-zinc-200'
                      } ${s.is_active ? '' : 'opacity-50'}`}
                    >
                      {s.image_url ? (
                        <img src={s.image_url} alt="" className="h-6 w-6 rounded-full object-cover" />
                      ) : (
                        <span className="flex h-6 w-6 items-center justify-center rounded-full bg-zinc-100 dark:bg-zinc-800 text-zinc-400 dark:text-zinc-500"><Layers size={12} /></span>
                      )}
                      {s.name}{s.price > 0 && <span className="opacity-60">+{money(s.price)}</span>}
                    </button>
                  );
                })}
              </div>
            )}
            <p className="mt-1.5 text-[10px] text-zinc-400 dark:text-zinc-500">{t('menu.supplements_pick_hint')}</p>
          </div>

          <label className="flex items-center gap-2 text-sm font-semibold text-zinc-700 dark:text-zinc-300">
            <input type="checkbox" checked={form.is_available} onChange={(e) => setForm({ ...form, is_available: e.target.checked })} className="h-4 w-4 accent-orange-500" />
            {t('menu.visible_on_menu')}
          </label>

          {error && <p className="rounded-xl bg-red-50 px-3 py-2 text-xs font-medium text-red-600">{error}</p>}

          <button onClick={save} disabled={saving || uploading} className="w-full rounded-xl bg-brand-500 py-3 font-display text-sm font-bold text-white shadow-lg shadow-orange-500/30 hover:bg-brand-600 disabled:opacity-60">
            {saving ? t('common.saving') : editing ? t('common.save') : t('menu.create_product')}
          </button>
        </div>
      </Modal>
    </div>
  );
}
