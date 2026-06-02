# ✈️ FlightSim3D v2.0 - MATLAB 3D Uçuş Simülatörü

Bu proje, MATLAB ortamında harici hiçbir oyun motoruna (Unity, Unreal vb.) ihtiyaç duymadan, tamamen yerleşik matematiksel ve grafiksel fonksiyonlar kullanılarak sıfırdan geliştirilmiş **3 boyutlu bir uçuş ve it dalaşı (dogfight) simülatörüdür**. 

Proje; aerodinamik kuvvet modellemelerini, klavye kesme tabanlı (event-driven) uçuş kontrollerini, askeri HUD (Head-Up Display) arayüzünü ve dinamik yapay zekaya (AI) sahip düşman uçaklarını gerçek zamanlı bir döngü (`timer`) mimarisi altında birleştirir.

## 🛠️ Teknik Mimari ve Geliştirici Detayları

Yazılım mühendisliği ve bilgisayar grafiği açısından projenin arkasındaki temel yapılar şunlardır:

* **Gerçek Zamanlı Oyun Döngüsü (Game Loop):** Proje, asenkron çalışan ve saniyede ~30 kare (33ms periyot) örnekleme yapan `fixedRate` modunda bir MATLAB `timer` nesnesi üzerinde döner. Fizik, AI, çarpışma algılama ve render adımları bu döngüde senkronize edilir.
* **Matematiksel Dönüşüm Matrisleri (Quaternion & Euler Formulations):** Uçağın uzaydaki pitch, roll ve yaw yönelimleri, özel Euler ileri yön vektörleri (`eulerFwd`) ve 3B rotasyon matrisleri kullanılarak uçağın yerel koordinat sisteminden dünya koordinat sistemine transpoze edilir (`R * lo + pos`).
* **Morfolojik ve Fizik tabanlı Güncellemeler:**
  * **Stall (Pervane Tutunma Kaybı) Kontrolü:** Hız kritik sınırın (58 kts) altına düştüğünde yerçekimi ivmesi yapay olarak artırılarak aerodinamik kaldırma kuvveti kaybı modellenir.
  * **Parçacık Motoru (Particle Engine):** Patlamalar ve afterburner efektleri için yön, hız, sönümlenme katsayısı ve yaşam süresi (life time) parametrelerine sahip dinamik nesneler üretilir.

## 🎮 Kontroller ve Kullanım

| Tuş | Fonksiyon | Açıklama |
| :--- | :--- | :--- |
| **↑ / ↓** | Pitch (Yunuslama) | Uçağın burnunu yukarı kaldırır veya aşağı indirir. |
| **← / →** | Roll / Yaw | Uçağı kanat ekseninde yatırır ve yönünü değiştirir. |
| **W / S** | Throttle (Gaz) | Motor gücünü artırır / azaltır (%92 üzeri Afterburner açar). |
| **Space (Boşluk)** | Fire Cannon | Üçlü makineli top atışı gerçekleştirir. |
| **B** | Drop Bomb | Stratejik kara hedeflerine serbest düşümlü bomba bırakır (Görev 2). |
| **G** | Landing Gear | İniş takımlarını açar (▼ DOWN) veya kapatır (▲ UP). |
| **C** | Camera Mode | Kamera açısını değiştirir (Chase, Cockpit, Wing, Top-Down). |
| **ESC** | Pause | Oyunu anlık olarak duraklatır. |

## 🚀 Görev Senaryoları (Mission Tree)

Simülatör, ardışık yüklenen 3 farklı askeri ve sivil görev mimarisine sahiptir:
1. **Hava Üstünlüğü (Dogfight):** Dinamik yapay zekaya (Fighter, Interceptor, Bomber) sahip 5 düşman uçağının imha edilmesi.
2. **Stratejik Bombalama:** Kara koordin
