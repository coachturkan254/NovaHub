
import { supabase } from "./supabase.js";

// ==========================================
// NOVAHUB - AUTHENTICATION SYSTEM
// ==========================================

const form = document.getElementById("auth-form");

const usernameInput = document.getElementById("full-name");
const emailInput = document.getElementById("email");
const passwordInput = document.getElementById("password");
const confirmPasswordInput = document.getElementById("confirm-password");
const phoneInput = document.getElementById("phone");
const countryInput = document.getElementById("country");

const nameField = document.getElementById("name-field");
const phoneField = document.getElementById("phone-field");
const countryField = document.getElementById("country-field");
const confirmPasswordField = document.getElementById("confirm-password-field");

const message = document.getElementById("message");
const submitButton = document.getElementById("submit-button");

const heading = document.getElementById("heading");
const subtitle = document.getElementById("subtitle");
const switchLabel = document.getElementById("switch-label");
const switchButton = document.getElementById("switch-mode");

let isSignUp = false;
let isRedirecting = false;

// ==========================================
// COUNTRY AND CURRENCY SETTINGS
// ==========================================

const countryCurrencies = {
  "Kenya": "KES",
  "Uganda": "UGX",
  "Tanzania": "TZS",
  "Rwanda": "RWF",
  "Burundi": "BIF",
  "Nigeria": "NGN",
  "Ghana": "GHS",
  "South Africa": "ZAR",
  "United States": "USD",
  "United Kingdom": "GBP",
  "Canada": "CAD",
  "India": "INR"
};

function getCurrency(country) {
  return countryCurrencies[country] || null;
}

// ==========================================
// MESSAGE HANDLING
// ==========================================

function showMessage(text, type = "") {
  message.textContent = text;
  message.className = type;
}

// ==========================================
// REDIRECT TO DASHBOARD
// ==========================================

function goToDashboard() {
  if (isRedirecting) return;

  isRedirecting = true;
  window.location.replace("./dashboard.html");
}

// ==========================================
// NOVA ORBIT AUTHENTICATION SUCCESS ANIMATIONS
// ==========================================

let novaSuccessStyleAdded = false;

function celebrateSuccess(kind = "login") {
  const isRegistration = kind === "registration";
  const overlay = document.createElement("div");
  overlay.className = `nova-success-overlay ${isRegistration ? "nova-registration" : "nova-login"}`;
  overlay.setAttribute("role", "status");
  overlay.setAttribute("aria-live", "assertive");

  if (!novaSuccessStyleAdded) {
    const style = document.createElement("style");
    style.id = "nova-success-animation-styles";
    style.textContent = `
      .nova-success-overlay {
        position: fixed; inset: 0; z-index: 10000;
        display: grid; place-items: center; padding: 24px;
        background: rgba(5, 15, 11, .78);
        backdrop-filter: blur(13px);
        -webkit-backdrop-filter: blur(13px);
        animation: novaOverlayIn .28s ease both;
      }
      .nova-success-card {
        width: min(100%, 340px); padding: 34px 25px 30px;
        text-align: center; border-radius: 25px;
        border: 1px solid rgba(217,194,138,.30);
        background: linear-gradient(155deg, rgba(29,57,43,.98), rgba(12,29,21,.98));
        box-shadow: 0 25px 90px rgba(0,0,0,.48), 0 0 45px rgba(45,121,88,.17);
        animation: novaCardIn .55s cubic-bezier(.2,.85,.25,1.15) both;
      }
      .nova-success-orbit {
        position: relative; width: 104px; height: 104px;
        margin: 0 auto 23px; display: grid; place-items: center;
        border: 2px solid #d9c28a; border-radius: 50%;
        box-shadow: 0 0 22px rgba(217,194,138,.22), inset 0 0 18px rgba(217,194,138,.08);
      }
      .nova-success-orbit::before {
        content: ""; position: absolute; width: 122px; height: 43px;
        border: 2px solid #58a77b; border-radius: 50%;
        transform: rotate(-34deg); animation: novaOrbitSpin 1.15s ease-out both;
      }
      .nova-success-orbit::after {
        content: ""; position: absolute; inset: -9px;
        border: 1px solid rgba(217,194,138,.25); border-radius: 50%;
        animation: novaRingPulse 1.4s ease-out both;
      }
      .nova-success-letter {
        color: #f7f3e8; font: 800 43px/1 Outfit, sans-serif;
        text-shadow: 0 0 20px rgba(217,194,138,.28);
      }
      .nova-success-check {
        position: absolute; right: -2px; bottom: -1px;
        width: 34px; height: 34px; display: grid; place-items: center;
        border: 3px solid #173b2b; border-radius: 50%;
        color: #082015; background: #8ed3a9; font-size: 20px; font-weight: 900;
        transform: scale(0); animation: novaCheckIn .38s .58s cubic-bezier(.2,.9,.3,1.4) forwards;
      }
      .nova-success-title {
        margin: 0 0 9px; color: #f7f3e8;
        font: 700 25px/1.2 Outfit, sans-serif; letter-spacing: -.5px;
      }
      .nova-success-copy {
        margin: 0; color: #b9c9bc; font: 400 14px/1.65 'DM Sans', sans-serif;
      }
      .nova-success-brand {
        margin-top: 23px; color: #e2ce9b;
        font: 800 10px/1 'DM Sans', sans-serif; letter-spacing: 3px;
      }
      .nova-registration .nova-success-orbit {
        border-color: #e4ca86;
        box-shadow: 0 0 28px rgba(217,194,138,.32), inset 0 0 20px rgba(217,194,138,.12);
      }
      .nova-registration .nova-success-orbit::before { border-color: #d9c28a; }
      .nova-spark {
        position: absolute; color: #e8d49b; pointer-events: none;
        font-size: 17px; opacity: 0;
        animation: novaSparkle 1.45s ease-out forwards;
      }
      .nova-spark:nth-child(2) { left: 16%; top: 31%; animation-delay: .12s; }
      .nova-spark:nth-child(3) { right: 17%; top: 27%; animation-delay: .3s; }
      .nova-spark:nth-child(4) { left: 22%; bottom: 25%; animation-delay: .42s; }
      .nova-spark:nth-child(5) { right: 21%; bottom: 24%; animation-delay: .2s; }
      @keyframes novaOverlayIn { from { opacity: 0; } to { opacity: 1; } }
      @keyframes novaCardIn { from { opacity: 0; transform: translateY(18px) scale(.94); } to { opacity: 1; transform: translateY(0) scale(1); } }
      @keyframes novaOrbitSpin { from { transform: rotate(-34deg) scale(.72); } to { transform: rotate(326deg) scale(1); } }
      @keyframes novaRingPulse { 0% { opacity: 0; transform: scale(.82); } 55% { opacity: .8; } 100% { opacity: 0; transform: scale(1.18); } }
      @keyframes novaCheckIn { to { transform: scale(1); } }
      @keyframes novaSparkle { 0% { opacity: 0; transform: scale(.3) rotate(-30deg); } 35% { opacity: 1; transform: scale(1.15) rotate(15deg); } 100% { opacity: 0; transform: scale(.7) rotate(55deg); } }
      @media (prefers-reduced-motion: reduce) {
        .nova-success-overlay, .nova-success-card, .nova-success-orbit::before,
        .nova-success-orbit::after, .nova-success-check, .nova-spark {
          animation-duration: .01ms !important; animation-delay: 0ms !important;
        }
        .nova-success-check { transform: scale(1); }
      }
    `;
    document.head.appendChild(style);
    novaSuccessStyleAdded = true;
  }

  const card = document.createElement("div");
  card.className = "nova-success-card";
  card.innerHTML = `
    <div class="nova-success-orbit">
      <span class="nova-success-letter">N</span>
      <span class="nova-success-check" aria-hidden="true">✓</span>
    </div>
    <h2 class="nova-success-title">${isRegistration ? "Welcome to NovaHub!" : "Welcome back!"}</h2>
    <p class="nova-success-copy">${isRegistration ? "Your account is ready. Your journey starts now." : "You're signed in successfully. Opening your workspace..."}</p>
    <p class="nova-success-brand">NOVA HUB</p>
  `;
  overlay.appendChild(card);

  if (isRegistration) {
    ["✦", "✧", "✦", "✧"].forEach((symbol, index) => {
      const spark = document.createElement("span");
      spark.className = "nova-spark";
      spark.textContent = symbol;
      spark.style.animationDelay = (index * 0.13) + "s";
      overlay.appendChild(spark);
    });
  }

  document.body.appendChild(overlay);
}

// ==========================================
// SWITCH LOGIN / REGISTRATION
// ==========================================

function setMode(signUp) {
  isSignUp = signUp;

  showMessage("");
  form.reset();

  if (isSignUp) {
    heading.textContent = "Create your account.";
    subtitle.textContent =
      "Join NovaHub and discover new opportunities.";

    nameField.classList.remove("hidden");
    phoneField.classList.remove("hidden");
    countryField.classList.remove("hidden");
    confirmPasswordField.classList.remove("hidden");

    usernameInput.required = true;
    phoneInput.required = true;
    countryInput.required = true;
    confirmPasswordInput.required = true;

    passwordInput.autocomplete = "new-password";

    submitButton.textContent = "Create account";
    switchLabel.textContent = "Already have an account?";
    switchButton.textContent = "Sign in";
  } else {
    heading.textContent = "Welcome back.";
    subtitle.textContent =
      "Sign in and continue your journey with NovaHub.";

    nameField.classList.add("hidden");
    phoneField.classList.add("hidden");
    countryField.classList.add("hidden");
    confirmPasswordField.classList.add("hidden");

    usernameInput.required = false;
    phoneInput.required = false;
    countryInput.required = false;
    confirmPasswordInput.required = false;

    passwordInput.autocomplete = "current-password";

    submitButton.textContent = "Sign in";
    switchLabel.textContent = "New to NovaHub?";
    switchButton.textContent = "Create account";
  }
}

switchButton.addEventListener("click", () => {
  setMode(!isSignUp);
});

// ==========================================
// VALIDATION
// ==========================================

function validateRegistration() {
  const username = usernameInput.value.trim();
  const phone = phoneInput.value.trim();
  const country = countryInput.value;
  const password = passwordInput.value;
  const confirmPassword = confirmPasswordInput.value;

  if (username.length < 3 || username.length > 30) {
    return "Username must contain 3–30 characters.";
  }

  if (!/^[a-zA-Z0-9_]+$/.test(username)) {
    return "Username can only contain letters, numbers and underscores.";
  }

  if (!country) {
    return "Please select your country.";
  }

  if (!/^\+?[0-9\s\-()]{7,20}$/.test(phone)) {
    return "Please enter a valid phone number.";
  }

  if (password.length < 8) {
    return "Your password must contain at least 8 characters.";
  }

  if (password !== confirmPassword) {
    return "Your passwords do not match.";
  }

  return null;
}

// ==========================================
// FRIENDLY ERROR MESSAGES
// ==========================================

function friendlyError(error) {
  const text = (error.message || "").toLowerCase();

  if (text.includes("already registered")) {
    return "This email is already registered. Please sign in.";
  }

  if (text.includes("duplicate key") && text.includes("username")) {
    return "That username is already taken. Please choose another.";
  }

  if (text.includes("profiles_phone_unique")) {
    return "This phone number is already registered.";
  }

  if (text.includes("invalid login credentials")) {
    return "Incorrect email or password.";
  }

  if (text.includes("email not confirmed")) {
    return "Please confirm your email address before signing in.";
  }

  if (text.includes("password")) {
    return error.message;
  }

  return error.message || "Something went wrong. Please try again.";
}

// ==========================================
// AUTHENTICATION SUBMISSION
// ==========================================

form.addEventListener("submit", async (event) => {
  event.preventDefault();

  if (isRedirecting) return;

  const email = emailInput.value.trim().toLowerCase();
  const password = passwordInput.value;

  showMessage("");

  if (!email || !password) {
    showMessage("Please enter your email and password.", "error");
    return;
  }

  if (isSignUp) {
    const validationError = validateRegistration();

    if (validationError) {
      showMessage(validationError, "error");
      return;
    }
  }

  submitButton.disabled = true;

  submitButton.textContent = isSignUp
    ? "Creating your account..."
    : "Signing you in...";

  try {
    if (isSignUp) {
      const username = usernameInput.value.trim();
      const phone = phoneInput.value.trim();
      const country = countryInput.value;
      const currency = getCurrency(country);

      const referralCode = new URLSearchParams(
        window.location.search
      ).get("ref");

      const { data, error } = await supabase.auth.signUp({
        email,
        password,
        options: {
          data: {
            username,
            phone,
            country,
            currency,
            referral_code: referralCode || null
          }
        }
      });

      if (error) throw error;

      if (data.session) {
        showMessage(
          "Welcome to NovaHub! Your account has been created successfully.",
          "success"
        );

        celebrateSuccess("registration");

        setTimeout(goToDashboard, 1850);
      } else {
        showMessage(
          "Your account has been created. Please check your email to confirm your account before signing in.",
          "success"
        );
      }

    } else {
      const { data, error } =
        await supabase.auth.signInWithPassword({
          email,
          password
        });

      if (error) throw error;

      if (data.session) {
        showMessage(
          "Welcome back! Opening your dashboard...",
          "success"
        );

        celebrateSuccess("login");

        setTimeout(goToDashboard, 1350);
      }
    }

  } catch (error) {
    console.error("NovaHub authentication error:", error);

    showMessage(
      friendlyError(error),
      "error"
    );

  } finally {
    if (!isRedirecting) {
      submitButton.disabled = false;

      submitButton.textContent = isSignUp
        ? "Create account"
        : "Sign in";
    }
  }
});

// ==========================================
// INITIAL PAGE STATE
// ==========================================

setMode(false);

// ==========================================
// CHECK EXISTING SESSION
// ==========================================

async function checkExistingSession() {
  try {
    const { data, error } = await supabase.auth.getSession();

    if (error) throw error;

    if (data.session) {
      goToDashboard();
    }
  } catch (error) {
    console.error("Session check error:", error);
  }
}

checkExistingSession();
