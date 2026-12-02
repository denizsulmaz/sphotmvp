"use client";

import { useEffect, useState } from "react";
import { supabase } from "@/lib/supabase";
import { useAuth } from "@/context/AuthContext";
import { CATEGORIES } from "@/lib/types";
import { toFriendlyError } from "@/lib/friendlyError";
import { Save, AlertCircle, Camera, Check, Upload, Trash2, Globe, MapPin, X } from "lucide-react";
import { useToast } from "@/components/Toast";

export default function ProfileBuilder() {
  const { user, refreshProfile } = useAuth();
  const { showToast } = useToast();
  
  // Profile settings state
  const [bio, setBio] = useState("");
  const [basePrice, setBasePrice] = useState<string>("");
  const [selectedLocations, setSelectedLocations] = useState<string[]>([]);
  const [selectedCategories, setSelectedCategories] = useState<string[]>([]);
  const [portfolioUrls, setPortfolioUrls] = useState<string[]>([]);
  const [uploadingCount, setUploadingCount] = useState(0);
  const [previewUrl, setPreviewUrl] = useState<string | null>(null);
  const [avatarUrl, setAvatarUrl] = useState("");
  
  // Meta filters state
  const [instagram, setInstagram] = useState("");
  const [instagramUrl, setInstagramUrl] = useState("");
  const [languages, setLanguages] = useState<string[]>([]);
  const [englishLevel, setEnglishLevel] = useState("Basic");
  const [responseSpeed, setResponseSpeed] = useState("1–3 hours");
  const [deliveryTime, setDeliveryTime] = useState("1 week");
  const [styles, setStyles] = useState<string[]>([]);
  const [isApproved, setIsApproved] = useState(false);
  const [publicCode, setPublicCode] = useState("");
  const [timezone, setTimezone] = useState("Asia/Seoul");

  // UI state
  const [loading, setLoading] = useState(true);
  const [saveLoading, setSaveLoading] = useState(false);
  const [uploadingAvatar, setUploadingAvatar] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [success, setSuccess] = useState(false);

  const availableLocations = [
    "Historical / Landmarks",
    "Indoor / Studio",
    "Nature / Parks",
    "Outdoor / City etc",
    "Hongdae",
    "Gangnam",
    "Myeongdong",
    "Itaewon"
  ];

  const availableLanguages = ["English", "Korean", "Chinese", "Japanese", "Russian", "Spanish"];
  const englishLevels = ["Basic", "Conversational", "Fluent", "Native"];
  const responseSpeeds = ["Under 1 hour", "1–3 hours", "3–6 hours", "Over 6 hours"];
  const deliveryTimes = ["2-3 days", "1 week", "2 weeks", "Over 2 weeks"];

  // Close the preview modal on Escape.
  useEffect(() => {
    if (!previewUrl) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") setPreviewUrl(null);
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [previewUrl]);

  useEffect(() => {
    const fetchProfile = async () => {
      if (!user || !supabase) return;
      setLoading(true);
      try {
        const { data, error: dbError } = await supabase
          .from("photographer_profiles")
          .select("*")
          .eq("id", user.id)
          .single();

        if (dbError) throw dbError;

        if (data) {
          setBio(data.bio || "");
          setBasePrice(data.base_price !== null && data.base_price !== undefined ? String(data.base_price) : "");
          setSelectedLocations(data.locations || []);
          setSelectedCategories(data.categories || []);
          setPortfolioUrls(data.portfolio_urls || []);
          setInstagram(data.instagram || "");
          setInstagramUrl(data.instagram_url || "");
          setLanguages(data.languages || []);
          setEnglishLevel(data.english_level || "Basic");
          setResponseSpeed(data.response_speed || "1–3 hours");
          setDeliveryTime(data.delivery_time || "1 week");
          setStyles(data.styles || []);
          setIsApproved(data.is_approved || false);
          setPublicCode(data.public_code || "");
          setTimezone(data.timezone || "Asia/Seoul");
        }

        // Fetch user avatar
        const { data: userProfile, error: profileError } = await supabase
          .from("profiles")
          .select("avatar_url")
          .eq("id", user.id)
          .single();

        if (!profileError && userProfile) {
          setAvatarUrl(userProfile.avatar_url || "");
        }
      } catch (err: any) {
        console.error("Error fetching photographer profile:", err);
        setError("Failed to load profile. Please make sure you are registered as a Sphoter.");
      } finally {
        setLoading(false);
      }
    };

    fetchProfile();
  }, [user]);

  const handleAvatarUpload = async (e: React.ChangeEvent<HTMLInputElement>) => {
    if (!e.target.files || e.target.files.length === 0 || !user || !supabase) return;
    setUploadingAvatar(true);
    setError(null);

    const file = e.target.files[0];
    const fileExt = file.name.split(".").pop();
    const filePath = `${user.id}/avatar-${Date.now()}.${fileExt}`;

    try {
      const { error: uploadError } = await supabase.storage
        .from("avatars")
        .upload(filePath, file, { upsert: true });

      if (uploadError) throw uploadError;

      const { data: { publicUrl } } = supabase.storage
        .from("avatars")
        .getPublicUrl(filePath);

      const { error: updateError } = await supabase
        .from("profiles")
        .update({ avatar_url: publicUrl })
        .eq("id", user.id);

      if (updateError) throw updateError;

      setAvatarUrl(publicUrl);
      showToast("Profile picture updated successfully.", "success");
      // Refresh the cached profile so the navbar avatar updates — no page reload.
      await refreshProfile();
    } catch (err: any) {
      console.error("Avatar upload failed:", err);
      const msg = toFriendlyError(err, "Failed to upload avatar. Please try again.", "photographer_avatar_upload");
      setError(msg);
      showToast(msg, "error");
    } finally {
      setUploadingAvatar(false);
    }
  };

  const handleRemoveAvatar = async () => {
    if (!user || !supabase) return;
    if (!confirm("Are you sure you want to remove your profile picture?")) return;

    setUploadingAvatar(true);
    setError(null);

    try {
      const { error: updateError } = await supabase
        .from("profiles")
        .update({ avatar_url: "" })
        .eq("id", user.id);

      if (updateError) throw updateError;

      setAvatarUrl("");
      showToast("Profile picture removed.", "success");
      await refreshProfile();
    } catch (err: any) {
      console.error("Avatar removal failed:", err);
      const msg = toFriendlyError(err, "Failed to remove avatar. Please try again.", "photographer_avatar_remove");
      setError(msg);
      showToast(msg, "error");
    } finally {
      setUploadingAvatar(false);
    }
  };

  const handleSave = async (e: React.FormEvent) => {
    e.preventDefault();
    if (!user || !supabase) return;
    setSaveLoading(true);
    setError(null);
    setSuccess(false);

    let cleanInstagram = instagram.trim();
    if (cleanInstagram.includes("instagram.com/")) {
      const parts = cleanInstagram.split("instagram.com/");
      if (parts[1]) {
        cleanInstagram = parts[1].split(/[?#]/)[0].replace(/\/$/, "");
      }
    }
    cleanInstagram = cleanInstagram.replace(/^@/, "");
    const finalHandle = cleanInstagram ? `@${cleanInstagram}` : "";
    const finalUrl = cleanInstagram ? `https://www.instagram.com/${cleanInstagram}/` : "";

    try {
      const { error: updateError } = await supabase
        .from("photographer_profiles")
        .update({
          bio,
          base_price: basePrice ? Number(basePrice) : 0,
          locations: selectedLocations,
          categories: selectedCategories,
          portfolio_urls: portfolioUrls,
          instagram: finalHandle,
          instagram_url: finalUrl,
          languages,
          english_level: englishLevel,
          response_speed: responseSpeed,
          delivery_time: deliveryTime,
          styles,
          timezone,
        })
        .eq("id", user.id);

      if (updateError) throw updateError;
      setInstagram(finalHandle);
      setInstagramUrl(finalUrl);
      setSuccess(true);
      setTimeout(() => setSuccess(false), 3000);
    } catch (err: any) {
      console.error("Error updating profile:", err);
      setError(toFriendlyError(err, "Failed to update profile. Please try again.", "photographer_profile_save"));
    } finally {
      setSaveLoading(false);
    }
  };

  const handleFileUpload = async (e: React.ChangeEvent<HTMLInputElement>) => {
    if (!e.target.files || e.target.files.length === 0 || !user || !supabase) return;

    const remaining = 10 - portfolioUrls.length;
    if (remaining <= 0) {
      showToast("You can only upload a maximum of 10 portfolio images.", "error");
      return;
    }

    const files = Array.from(e.target.files);
    if (files.length > remaining) {
      showToast(`Only ${remaining} more image(s) allowed — uploading the first ${remaining}.`, "info");
    }
    const toUpload = files.slice(0, remaining);
    e.target.value = "";
    setUploadingCount(toUpload.length);

    const uploadedUrls: string[] = [];
    let failed = 0;
    let firstFailReason = "";
    for (const file of toUpload) {
      const fileExt = file.name.split(".").pop();
      const fileName = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}.${fileExt}`;
      const filePath = `${user.id}/${fileName}`;
      const { error: uploadError } = await supabase.storage
        .from("portfolios")
        .upload(filePath, file);
      if (uploadError) {
        console.error("Storage upload failed:", uploadError);
        failed++;
        if (!firstFailReason) firstFailReason = uploadError.message || "unknown error";
        setUploadingCount((c) => Math.max(0, c - 1));
        continue;
      }
      const { data: { publicUrl } } = supabase.storage
        .from("portfolios")
        .getPublicUrl(filePath);
      uploadedUrls.push(publicUrl);
      // Show the image as soon as its upload finishes (DB save happens once at the end).
      setPortfolioUrls((prev) => [...prev, publicUrl]);
      setUploadingCount((c) => Math.max(0, c - 1));
    }
    setUploadingCount(0);

    if (uploadedUrls.length > 0) {
      const newUrls = [...portfolioUrls, ...uploadedUrls];
      setPortfolioUrls(newUrls);
      const { error: dbUpdateError } = await supabase
        .from("photographer_profiles")
        .update({ portfolio_urls: newUrls })
        .eq("id", user.id);
      if (dbUpdateError) {
        console.error("Failed to save portfolio URLs:", dbUpdateError);
        showToast("Images uploaded but could not be saved. Please try again.", "error");
        return;
      }
    }

    if (failed > 0) {
      showToast(`${uploadedUrls.length} image(s) saved, ${failed} failed: ${firstFailReason}`, "error");
    } else {
      showToast(`${uploadedUrls.length} portfolio image(s) uploaded and saved.`, "success");
    }
  };

  const removePortfolioImage = async (indexToRemove: number) => {
    if (!user || !supabase) return;
    const newUrls = portfolioUrls.filter((_, idx) => idx !== indexToRemove);
    setPortfolioUrls(newUrls);
    try {
      const { error: updateError } = await supabase
        .from("photographer_profiles")
        .update({ portfolio_urls: newUrls })
        .eq("id", user.id);
      if (updateError) throw updateError;
      showToast("Portfolio image removed and saved.", "success");
    } catch (err: any) {
      console.error("Failed to update database after removing image:", err);
      showToast("Failed to remove image from database.", "error");
    }
  };

  const toggleLocation = (loc: string) => {
    setSelectedLocations(prev =>
      prev.includes(loc) ? prev.filter(l => l !== loc) : [...prev, loc]
    );
  };

  const toggleCategory = (cat: string) => {
    setSelectedCategories(prev =>
      prev.includes(cat) ? prev.filter(c => c !== cat) : [...prev, cat]
    );
  };

  const toggleLanguage = (lang: string) => {
    setLanguages(prev =>
      prev.includes(lang) ? prev.filter(l => l !== lang) : [...prev, lang]
    );
  };

  if (loading) {
    return (
      <div className="flex items-center justify-center min-h-[40vh]">
        <div className="w-8 h-8 border-4 border-accent border-t-transparent rounded-full animate-spin" />
      </div>
    );
  }

  return (
    <div className="space-y-6">
      
      {/* Header card */}
      <div className="bg-white dark:bg-zinc-950 border border-gray-100 dark:border-zinc-800 p-6 rounded-3xl shadow-sm flex flex-col sm:flex-row sm:items-center justify-between gap-4">
        <div>
          <div className="flex items-center gap-2">
            <h1 className="text-2xl font-black text-foreground dark:text-white">Studio Profile</h1>
            {publicCode && (
              <span className="px-2 py-0.5 bg-gray-100 dark:bg-zinc-800 text-gray-500 dark:text-zinc-400 rounded-md text-xs font-mono font-bold tracking-wider">
                #{publicCode}
              </span>
            )}
          </div>
          <p className="text-sm text-gray-500 dark:text-zinc-400 mt-1">Configure your bio, pricing, portfolio, and location tags.</p>
        </div>
        <div className="flex items-center gap-2">
          <span
            className={`px-3 py-1 rounded-full text-xs font-black uppercase tracking-wider ${
              isApproved
                ? "bg-emerald-500/10 text-emerald-600 dark:text-emerald-400 border border-emerald-500/20"
                : "bg-amber-500/10 text-amber-600 dark:text-amber-400 border border-amber-500/20"
            }`}
          >
            {isApproved ? "Approved & Public" : "Pending Admin Review"}
          </span>
        </div>
      </div>

      {error && (
        <div className="flex items-center gap-2 bg-red-50 dark:bg-red-950/20 text-red-600 dark:text-red-400 p-4 rounded-xl text-sm border border-red-100 dark:border-red-950/50">
          <AlertCircle size={18} />
          <span>{error}</span>
        </div>
      )}

      {success && (
        <div className="flex items-center gap-2 bg-emerald-50 dark:bg-emerald-950/20 text-emerald-600 dark:text-emerald-400 p-4 rounded-xl text-sm border border-emerald-100 dark:border-emerald-950/50">
          <Check size={18} />
          <span>Profile changes saved successfully!</span>
        </div>
      )}

      <form onSubmit={handleSave} className="grid grid-cols-1 md:grid-cols-12 gap-8">
        
        {/* Left Form Settings */}
        <div className="md:col-span-8 space-y-6">
          <div className="bg-white dark:bg-zinc-950 border border-gray-100 dark:border-zinc-800 rounded-3xl p-6 shadow-sm space-y-4">
            <h3 className="text-lg font-black text-foreground dark:text-white mb-2">Basic Info</h3>
            
            {/* Profile Picture Upload Block */}
            <div className="flex items-center gap-4 mb-6 p-4 bg-gray-50 dark:bg-zinc-900 rounded-2xl border border-gray-100 dark:border-zinc-800/50">
              <div className="relative w-20 h-20 rounded-full overflow-hidden bg-gray-200 dark:bg-zinc-800 shrink-0 border-2 border-gray-100 dark:border-zinc-800 flex items-center justify-center">
                {avatarUrl ? (
                  <img
                    src={avatarUrl}
                    alt="Profile"
                    className="w-full h-full object-cover"
                  />
                ) : (
                  <Camera size={24} className="text-gray-400" />
                )}
                {uploadingAvatar && (
                  <div className="absolute inset-0 bg-black/50 flex items-center justify-center">
                    <span className="w-5 h-5 border-2 border-white border-t-transparent rounded-full animate-spin" />
                  </div>
                )}
              </div>
              <div className="space-y-1.5">
                <p className="text-sm font-bold text-foreground dark:text-white">Profile Picture</p>
                <div className="flex items-center gap-2">
                  <label className="cursor-pointer px-3.5 py-2 bg-black dark:bg-white text-white dark:text-black text-xs font-black rounded-xl hover:opacity-90 transition-all flex items-center gap-1.5 shadow-sm">
                    <Upload size={12} />
                    <span>Upload Image</span>
                    <input
                      type="file"
                      accept="image/*"
                      onChange={handleAvatarUpload}
                      className="hidden"
                      disabled={uploadingAvatar}
                    />
                  </label>
                  {avatarUrl && !avatarUrl.includes("default-profile") && (
                    <button
                      type="button"
                      onClick={handleRemoveAvatar}
                      className="px-3.5 py-2 bg-red-50 dark:bg-red-950/20 text-red-600 dark:text-red-400 text-xs font-black rounded-xl hover:bg-red-100 dark:hover:bg-red-950/50 transition-all flex items-center gap-1.5 border border-red-100 dark:border-red-950/20"
                    >
                      <Trash2 size={12} />
                      <span>Remove</span>
                    </button>
                  )}
                </div>
              </div>
            </div>

            <div className="grid grid-cols-1 sm:grid-cols-2 gap-4">
              <div>
                <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-1.5">Starting Price (KRW / Hour)</label>
                <input
                  type="number"
                  required
                  value={basePrice}
                  onChange={(e) => setBasePrice(e.target.value.replace(/^0+(?=\d)/, ''))}
                  className="w-full bg-gray-50 dark:bg-zinc-900 border border-gray-200 dark:border-zinc-800 rounded-xl py-3 px-4 text-sm outline-none text-foreground dark:text-white"
                />
              </div>
              <div>
                <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-1.5">Instagram Handle</label>
                <input
                  type="text"
                  placeholder="@joshfotos_"
                  value={instagram}
                  onChange={(e) => setInstagram(e.target.value)}
                  className="w-full bg-gray-50 dark:bg-zinc-900 border border-gray-200 dark:border-zinc-800 rounded-xl py-3 px-4 text-sm outline-none text-foreground dark:text-white"
                />
                {instagram && (
                  <p className="text-xs text-gray-400 mt-1.5">
                    Preview link:{" "}
                    <a
                      href={(() => {
                        let h = instagram.trim();
                        if (h.includes("instagram.com/")) {
                          const p = h.split("instagram.com/");
                          if (p[1]) h = p[1].split(/[?#]/)[0].replace(/\/$/, "");
                        }
                        h = h.replace(/^@/, "");
                        return h ? `https://www.instagram.com/${h}/` : "";
                      })()}
                      target="_blank"
                      rel="noopener noreferrer"
                      className="text-amber-500 dark:text-accent underline hover:opacity-80 transition-opacity"
                    >
                      {(() => {
                        let h = instagram.trim();
                        if (h.includes("instagram.com/")) {
                          const p = h.split("instagram.com/");
                          if (p[1]) h = p[1].split(/[?#]/)[0].replace(/\/$/, "");
                        }
                        h = h.replace(/^@/, "");
                        return h ? `https://www.instagram.com/${h}/` : "";
                      })()}
                    </a>
                  </p>
                )}
              </div>
            </div>

            <div>
              <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-1.5">Studio Timezone</label>
              <select
                value={timezone}
                onChange={(e) => setTimezone(e.target.value)}
                className="w-full bg-gray-50 dark:bg-zinc-900 border border-gray-200 dark:border-zinc-800 rounded-xl py-3 px-4 text-sm outline-none text-foreground dark:text-white"
              >
                <option value="Asia/Seoul">Seoul (GMT+9)</option>
                <option value="Asia/Tokyo">Tokyo (GMT+9)</option>
                <option value="Asia/Singapore">Singapore (GMT+8)</option>
                <option value="Europe/London">London (GMT+0/+1)</option>
                <option value="Europe/Paris">Paris (GMT+1/+2)</option>
                <option value="Europe/Istanbul">Istanbul (GMT+3)</option>
                <option value="America/New_York">New York (GMT-5/-4)</option>
                <option value="Australia/Sydney">Sydney (GMT+10/+11)</option>
              </select>
            </div>

            <div>
              <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-1.5">Studio Bio</label>
              <textarea
                placeholder="Tell clients about your photography style, experiences, and equipment..."
                value={bio}
                onChange={(e) => setBio(e.target.value)}
                rows={5}
                className="w-full bg-gray-50 dark:bg-zinc-900 border border-gray-200 dark:border-zinc-800 rounded-xl p-4 text-sm outline-none text-foreground dark:text-white resize-none"
              />
            </div>
          </div>

          {/* Tag Selectors */}
          <div className="bg-white dark:bg-zinc-950 border border-gray-100 dark:border-zinc-800 rounded-3xl p-6 shadow-sm space-y-4">
            <h3 className="text-lg font-black text-foreground dark:text-white flex items-center gap-2.5">
              <span className="w-8 h-8 rounded-lg bg-black dark:bg-zinc-800 flex items-center justify-center text-accent shrink-0">
                <MapPin size={16} />
              </span>
              Locations & Categories
            </h3>

            {/* Locations */}
            <div>
              <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-2">Locations Served</label>
              <div className="flex flex-wrap gap-2">
                {availableLocations.map(loc => {
                  const active = selectedLocations.includes(loc);
                  return (
                    <button
                      key={loc}
                      type="button"
                      onClick={() => toggleLocation(loc)}
                      className={`px-3 py-1.5 rounded-lg text-xs font-bold transition-all border ${
                        active
                          ? "border-accent bg-accent/10 text-black dark:text-white font-black"
                          : "border-gray-200 dark:border-zinc-800 text-gray-500 dark:text-zinc-400"
                      }`}
                    >
                      {loc}
                    </button>
                  );
                })}
              </div>
            </div>

            {/* Categories */}
            <div className="pt-2">
              <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-2">Global Categories</label>
              <div className="flex flex-wrap gap-2">
                {CATEGORIES.map(cat => {
                  const active = selectedCategories.includes(cat);
                  return (
                    <button
                      key={cat}
                      type="button"
                      onClick={() => toggleCategory(cat)}
                      className={`px-3 py-1.5 rounded-lg text-xs font-bold transition-all border ${
                        active
                          ? "border-accent bg-accent/10 text-black dark:text-white font-black"
                          : "border-gray-200 dark:border-zinc-800 text-gray-500 dark:text-zinc-400"
                      }`}
                    >
                      {cat}
                    </button>
                  );
                })}
              </div>
            </div>
          </div>

          {/* Portfolio Portfolio Image list */}
          <div className="bg-white dark:bg-zinc-950 border border-gray-100 dark:border-zinc-800 rounded-3xl p-6 shadow-sm space-y-4">
            <div className="flex justify-between items-center mb-2">
              <h3 className="text-lg font-black text-foreground dark:text-white flex items-center gap-2.5">
                <span className="w-8 h-8 rounded-lg bg-black dark:bg-zinc-800 flex items-center justify-center text-accent shrink-0">
                  <Camera size={16} />
                </span>
                Portfolio ({portfolioUrls.length}/10)
              </h3>
              <label className={`flex items-center gap-1.5 text-xs font-black bg-black dark:bg-white text-white dark:text-black px-3.5 py-2 rounded-full transition-opacity ${uploadingCount > 0 ? "opacity-50 cursor-not-allowed" : "cursor-pointer hover:opacity-90"}`}>
                {uploadingCount > 0 ? (
                  <span className="w-3 h-3 border-2 border-current border-t-transparent rounded-full animate-spin" />
                ) : (
                  <Upload size={12} />
                )}
                {uploadingCount > 0 ? "Uploading…" : "Upload Photos"}
                <input
                  type="file"
                  accept="image/*"
                  multiple
                  onChange={handleFileUpload}
                  className="hidden"
                  disabled={uploadingCount > 0}
                />
              </label>
            </div>

            {portfolioUrls.length === 0 && uploadingCount === 0 ? (
              <div className="py-12 border-2 border-dashed border-gray-200 dark:border-zinc-800 text-center rounded-2xl">
                <p className="text-sm text-gray-400 dark:text-zinc-500">No images uploaded. Add up to 10 photos.</p>
              </div>
            ) : (
              <div className="grid grid-cols-2 sm:grid-cols-3 md:grid-cols-4 gap-3">
                {portfolioUrls.map((url, idx) => (
                  <div key={idx} className="relative aspect-square rounded-xl overflow-hidden group border border-gray-100 dark:border-zinc-800 bg-gray-100 dark:bg-zinc-900">
                    <button
                      type="button"
                      onClick={() => setPreviewUrl(url)}
                      className="w-full h-full cursor-zoom-in"
                      title="Click to preview"
                    >
                      <img
                        src={url}
                        alt={`Portfolio ${idx + 1}`}
                        className="w-full h-full object-cover"
                        onError={(e) => {
                          // Broken URL (e.g. legacy manually-entered link): show a
                          // neutral placeholder so the photographer can still remove it.
                          e.currentTarget.style.display = "none";
                          e.currentTarget.parentElement!.classList.add("flex", "items-center", "justify-center");
                          e.currentTarget.parentElement!.insertAdjacentHTML(
                            "beforeend",
                            '<span class="text-[10px] font-bold text-gray-400 dark:text-zinc-500 px-2 text-center">Image unavailable — remove it</span>'
                          );
                        }}
                      />
                    </button>
                    <button
                      type="button"
                      onClick={() => removePortfolioImage(idx)}
                      className="absolute top-2 right-2 p-1.5 bg-black/60 hover:bg-black/80 rounded-md text-white opacity-0 group-hover:opacity-100 transition-opacity"
                      title="Remove Image"
                    >
                      <Trash2 size={14} />
                    </button>
                  </div>
                ))}
                {Array.from({ length: uploadingCount }).map((_, i) => (
                  <div
                    key={`uploading-${i}`}
                    className="relative aspect-square rounded-xl border border-gray-100 dark:border-zinc-800 bg-gray-50 dark:bg-zinc-900 flex items-center justify-center"
                  >
                    <div className="w-6 h-6 border-2 border-accent border-t-transparent rounded-full animate-spin" />
                  </div>
                ))}
              </div>
            )}
          </div>
        </div>

        {/* Right Sidebar Form Settings */}
        <div className="md:col-span-4 space-y-6">
          <div className="bg-white dark:bg-zinc-950 border border-gray-100 dark:border-zinc-800 rounded-3xl p-6 shadow-sm space-y-4">
            <h3 className="text-base font-black text-foreground dark:text-white flex items-center gap-2.5">
              <span className="w-7 h-7 rounded-md bg-black dark:bg-zinc-800 flex items-center justify-center text-accent shrink-0">
                <Globe size={14} />
              </span>
              Service Performance
            </h3>

            {/* Languages */}
            <div>
              <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-2">Languages Spoken</label>
              <div className="flex flex-wrap gap-1.5">
                {availableLanguages.map(lang => {
                  const active = languages.includes(lang);
                  return (
                    <button
                      key={lang}
                      type="button"
                      onClick={() => toggleLanguage(lang)}
                      className={`px-2.5 py-1 rounded-md text-[11px] font-bold border ${
                        active
                          ? "border-accent bg-accent/10 text-black dark:text-white font-black"
                          : "border-gray-200 dark:border-zinc-800 text-gray-500 dark:text-zinc-400"
                      }`}
                    >
                      {lang}
                    </button>
                  );
                })}
              </div>
            </div>

            {/* English Level */}
            <div>
              <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-1.5">English Proficiency</label>
              <select
                value={englishLevel}
                onChange={(e) => setEnglishLevel(e.target.value)}
                className="w-full bg-gray-50 dark:bg-zinc-900 border border-gray-200 dark:border-zinc-800 rounded-xl py-3 px-4 text-sm outline-none text-foreground dark:text-white"
              >
                {englishLevels.map(lvl => (
                  <option key={lvl} value={lvl}>{lvl}</option>
                ))}
              </select>
            </div>

            {/* Response Speed */}
            <div>
              <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-1.5">Response Speed</label>
              <select
                value={responseSpeed}
                onChange={(e) => setResponseSpeed(e.target.value)}
                className="w-full bg-gray-50 dark:bg-zinc-900 border border-gray-200 dark:border-zinc-800 rounded-xl py-3 px-4 text-sm outline-none text-foreground dark:text-white"
              >
                {responseSpeeds.map(spd => (
                  <option key={spd} value={spd}>{spd}</option>
                ))}
              </select>
            </div>

            {/* Delivery Time */}
            <div>
              <label className="block text-xs font-black uppercase tracking-wider text-gray-400 dark:text-zinc-500 mb-1.5">Delivery Time</label>
              <select
                value={deliveryTime}
                onChange={(e) => setDeliveryTime(e.target.value)}
                className="w-full bg-gray-50 dark:bg-zinc-900 border border-gray-200 dark:border-zinc-800 rounded-xl py-3 px-4 text-sm outline-none text-foreground dark:text-white"
              >
                {deliveryTimes.map(dt => (
                  <option key={dt} value={dt}>{dt}</option>
                ))}
              </select>
            </div>

            <button
              type="submit"
              disabled={saveLoading}
              className="w-full py-3.5 bg-black dark:bg-white text-white dark:text-black font-black rounded-xl text-sm hover:opacity-90 transition-all flex items-center justify-center gap-2 mt-4"
            >
              {saveLoading ? (
                <span className="w-5 h-5 border-2 border-white dark:border-black border-t-transparent rounded-full animate-spin" />
              ) : (
                <>
                  <Save size={16} />
                  <span>Save Profile settings</span>
                </>
              )}
            </button>
          </div>
        </div>

      </form>

      {/* Portfolio image preview modal */}
      {previewUrl && (
        <div
          className="fixed inset-0 z-50 bg-black/80 flex items-center justify-center p-4 sm:p-8"
          onClick={() => setPreviewUrl(null)}
          role="dialog"
          aria-modal="true"
        >
          <button
            type="button"
            onClick={() => setPreviewUrl(null)}
            className="absolute top-4 right-4 p-2 bg-white/10 hover:bg-white/20 rounded-full text-white transition-colors"
            title="Close preview"
          >
            <X size={20} />
          </button>
          <img
            src={previewUrl}
            alt="Portfolio preview"
            className="max-w-full max-h-full object-contain rounded-2xl shadow-2xl"
            onClick={(e) => e.stopPropagation()}
          />
        </div>
      )}
    </div>
  );
}
